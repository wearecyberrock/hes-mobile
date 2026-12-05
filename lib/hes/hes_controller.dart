import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:installed_apps/app_info.dart';
import 'package:installed_apps/installed_apps.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../assimilis/links/hermes_link.dart';
import '../phone_agent/services/ai_service.dart';
import '../phone_agent/services/app_launcher_service.dart';
import '../phone_agent/services/screen_automation_service.dart';
import '../phone_agent/services/shizuku_service.dart';
import '../phone_agent/services/task_executor.dart';
import 'brain/actions.dart';
import 'brain/brain_router.dart';
import 'brain/game_master.dart';
import 'engine/addons.dart';
import 'engine/engine.dart';
import 'engine/models.dart';
import 'native/hes_native.dart';
import 'signals/phone_signals.dart';
import 'sync/hes_api.dart';
import 'sync/hes_update.dart';
import 'sync/snapshot.dart';
import 'tools/search_tools.dart';
import 'voice/hes_voice.dart';

class ChatLine {
  final bool fromPlayer;
  final String text;
  final String source;
  final DateTime at;
  final List<VideoHit> videos;
  final List<WebHit> links;
  /// Cards the brain drew for this reply (see `ui/cards.dart`).
  final List<Map<String, dynamic>> cards;
  /// The photo the player sent with this line.
  final String? imagePath;
  ChatLine(this.fromPlayer, this.text, {this.source = '', List<VideoHit>? videos, List<WebHit>? links, List<Map<String, dynamic>>? cards, this.imagePath})
      : at = DateTime.now(),
        videos = videos ?? const [],
        links = links ?? const [],
        cards = cards ?? const [];
}

/// The running System: owns the state file, runs brain actions, and keeps the Android side (guard, alarms) in step.
class HesController extends GetxService with WidgetsBindingObserver {
  static HesController get to => Get.find<HesController>();

  late HesState state;
  final rev = 0.obs; // bump to rebuild Obx widgets after a mutation
  final notices = <SystemNotice>[].obs; // shown as [SYSTEM] popups, newest last
  final chat = <ChatLine>[].obs;
  final syncStatus = ''.obs;
  final busy = false.obs;
  final passes = <String, int>{}; // package -> pass valid until (epoch ms)
  List<AppInfo> _apps = const [];
  Timer? _saveTimer;
  Timer? _tick;
  File? _file;

  HesEngine get e => HesEngine(state);

  Future<HesController> init() async {
    _file = File('${(await getApplicationDocumentsDirectory()).path}/hes_state.json');
    try {
      if (await _file!.exists()) {
        state = HesState.fromJson(jsonDecode(await _file!.readAsString()) as Map<String, dynamic>);
      } else {
        state = HesEngine.newPlayer();
      }
    } catch (err) {
      debugPrint('[HES] state file unreadable, keeping a copy and starting fresh: $err');
      try {
        await _file!.copy('${_file!.path}.broken-${DateTime.now().millisecondsSinceEpoch}');
      } catch (_) {}
      state = HesEngine.newPlayer();
    }
    WidgetsBinding.instance.addObserver(this);
    e.rollover(); // today's board is ready before the first frame
    unawaited(reconcile()); // native work (guard, alarms, reports) must never hold up boot: HES may be the home screen
    _tick = Timer.periodic(const Duration(minutes: 1), (_) => _minute());
    return this;
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _saveTimer?.cancel();
    super.onClose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) reconcile();
    if (s == AppLifecycleState.paused) saveNow();
  }

  // ── Persistence ──

  void changed() {
    rev.value++;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), saveNow);
  }

  Future<void> saveNow() async {
    _saveTimer?.cancel();
    final f = _file;
    if (f == null) return;
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(state.toJson()));
    await tmp.rename(f.path); // atomic replace: a crash never leaves half a file
  }

  // ── Notices & voice ──

  void announce(Iterable<SystemNotice> list, {bool speak = true}) {
    for (final n in list) {
      notices.add(n);
      if (notices.length > 6) notices.removeAt(0);
    }
    if (speak && state.settings.voiceOn && list.isNotEmpty) {
      final n = list.last;
      HesVoice.instance.say('${n.title}. ${n.body}');
    }
  }

  void dismissNotice(SystemNotice n) => notices.remove(n);

  // ── Lifecycle work ──

  /// Rollover, Pact cooldowns, native guard reports, alarms, scheduled snapshot.
  Future<void> reconcile() async {
    final out = <SystemNotice>[];
    out.addAll(e.rollover());
    if (e.settlePacts().isNotEmpty) out.add(const SystemNotice('SYSTEM // GUARD', 'PACT UPDATED', 'A Pact change finished its cooldown and is now active.'));
    for (final r in await HesNative.drainGuardReports()) {
      out.addAll(e.ingestGuardReport(r));
    }
    final launch = await HesNative.takeLaunchAlarm();
    if (launch != null) alarmRinging.value = launch;
    changed();
    await pushGuard();
    await scheduleAlarms();
    if (out.isNotEmpty) announce(out);
    unawaited(autoSync());
    if (state.settings.gameMaster) unawaited(review());
    unawaited(apiSync());
    if (state.settings.autoUpdate) unawaited(checkUpdate());
  }

  final alarmRinging = Rxn<Map<String, dynamic>>();

  void _minute() {
    final before = state.lastDayKey;
    final out = e.rollover();
    final pacts = e.settlePacts();
    passes.removeWhere((_, until) => until < DateTime.now().millisecondsSinceEpoch);
    if (out.isNotEmpty || pacts.isNotEmpty || before != state.lastDayKey) {
      changed();
      pushGuard();
      announce(out);
    }
    final h = DateTime.now().hour;
    if (DateTime.now().minute == 0 && h == state.settings.nightlyBriefHour) briefing(evening: true);
    final fired = Addons(e).runRules('daily');
    if (fired.isNotEmpty) {
      announce(fired, speak: h >= 7 && h < 23);
      changed();
    }
    if (DateTime.now().minute % 15 == 0) unawaited(autofillAddons());
    if (state.settings.gameMaster) unawaited(review());
    unawaited(apiSync());
    if (state.settings.autoUpdate) unawaited(checkUpdate());
  }

  // ── Assimilis HES API (telemetry up, reflex popups down) ──

  bool _apiBusy = false;
  bool _watchArmed = false; // the background popup check is (re)armed once per app run
  DateTime _apiLast = DateTime(2000);
  final apiStatus = ''.obs;

  List<({DateTime at, String host})> _blockedSites() => [
        for (final ev in state.events.where((ev) => ev.kind == 'guard' && ev.meta?['step'] == 'site_blocked'))
          (at: DateTime.fromMillisecondsSinceEpoch(ev.at), host: ev.meta?['reason'] == 'adult' ? 'adult site (blocked)' : '${ev.meta?['label'] ?? 'site'}'),
      ];

  /// Sends finished days and last night's sleep to the paired Assimilis, one day per request (a failure never
  /// resends a day the server already counted), then shows the popups Assimilis queued for this phone.
  Future<String?> apiSync({bool force = false}) async {
    if (_apiBusy || (!force && DateTime.now().difference(_apiLast).inMinutes < 30)) return null;
    if (!await HesApi.instance.paired) return null;
    _apiBusy = true;
    _apiLast = DateTime.now();
    try {
      var sent = 0;
      final days = await phoneSignals(fresh: true);
      final labels = {for (final a in await apps()) a.packageName: a.name};
      final blocked = _blockedSites();
      for (final d in days) {
        final b = HesApi.itemsFor([d], after: state.apiSentThrough, sleepAfter: state.apiSleepThrough, labels: labels, blocked: blocked);
        if (b.items.isEmpty) continue;
        final r = await HesApi.instance.pushTelemetry(b.items);
        sent += r.accepted;
        state
          ..apiSentThrough = b.through
          ..apiSleepThrough = b.sleepThrough;
        changed();
      }
      if (!_watchArmed) {
        final p = await HesApi.instance.pairing;
        if (p != null) await HesNative.popupWatch(HesApi.watchJson(p));
        _watchArmed = true;
      }
      final pops = await HesApi.instance.pendingPopups();
      for (final p in pops) {
        var action = 'dismiss';
        if (p.questTitle.isNotEmpty && !state.quests.any((q) => !q.completed && q.title == p.questTitle)) {
          e.addQuest(title: p.questTitle, kind: p.mode == 'hard' ? QuestKind.urgent : QuestKind.side, source: 'assimilis', expiresIn: const Duration(hours: 24));
          action = 'accept_quest';
        }
        announce([SystemNotice('ASSIMILIS // ${p.mode == 'hard' ? 'REFLEX' : 'SYSTEM'}', p.title.toUpperCase(), '${p.text}${p.questTitle.isEmpty ? '' : ' Quest: ${p.questTitle}.'}',
            p.mode == 'hard' ? NoticeLevel.urgent : NoticeLevel.info)]);
        try {
          await HesApi.instance.popupAction(p.id, action);
        } catch (_) {}
      }
      if (pops.isNotEmpty) changed();
      await HesNative.clearPopupNotes(); // shown here now: the background check's notifications can go
      final t = DateTime.now();
      return apiStatus.value = 'Synced ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} · $sent records sent${pops.isEmpty ? '' : ' · ${pops.length} popup${pops.length == 1 ? '' : 's'}'}';
    } catch (err) {
      return apiStatus.value = '$err';
    } finally {
      _apiBusy = false;
    }
  }

  // ── Game Master ──

  bool _reviewing = false;
  final gmStatus = ''.obs;

  /// The AI reviews the player (every few hours, and first thing each HES day) and may act within the limits in
  /// [GameMaster]. With no brain reachable, the built-in rules still catch the patterns that matter (sleep debt).
  Future<GmOutcome?> review({bool force = false}) async {
    final gm = GameMaster(e);
    if (_reviewing || (!force && (!gm.due() || !state.profile.onboarded))) return null;
    _reviewing = true;
    try {
      final morning = gm.morning;
      gm.markRun(); // marked first: a failing brain is retried in 3 hours, not every minute
      changed();
      var days = const <DaySignals>[];
      try {
        days = await phoneSignals(fresh: true);
      } catch (_) {}
      final labels = {for (final a in await apps()) a.packageName: a.name};
      Addons(e).autofill(days, labels: labels);
      final r = await HesBrain.instance.review(await GameMaster.role(), gm.brief(days, morning: morning, appLabels: labels));
      final idea = r == null ? Addons(e).fromData(days, labels: labels).firstOrNull : null; // no brain: the phone's own numbers still suggest
      final out = gm.apply(r?.actions ?? [...GameMaster.rules(days), if (idea != null) BrainAction('addon', {...idea.design, 'why': idea.why})]);
      if (out.refused.isNotEmpty) debugPrint('[HES game master] refused: ${out.refused.join(' · ')}');
      final h = DateTime.now().hour;
      if (out.notices.isNotEmpty) announce(out.notices, speak: h >= 7 && h < 23);
      final say = r?.reply.trim() ?? '';
      if (out.acted || (r?.cards.isNotEmpty ?? false)) {
        chat.add(ChatLine(false, say.isNotEmpty ? say : out.done.join('\n'), source: 'game master', cards: r?.cards ?? const []));
      }
      gmStatus.value = '${r == null ? 'Rules (no brain)' : 'Brain: ${r.source}'} · ${out.acted ? out.done.join(', ') : 'no move'}';
      changed();
      return out;
    } catch (err) {
      gmStatus.value = 'Review failed: $err';
      return null;
    } finally {
      _reviewing = false;
    }
  }

  Future<void> pushGuard() => HesNative.pushGuard(
        rules: state.guardRules.map((r) => r.toJson()).toList(),
        dailiesCleared: e.dailiesCleared,
        passesUntil: Map.of(passes),
        persona: state.settings.persona.name,
        penaltyZone: e.inPenaltyZone,
        blockAdultSites: state.settings.blockAdultSites,
        blockedSites: state.settings.blockedSites,
      );

  Future<void> scheduleAlarms() async {
    final now = DateTime.now();
    for (final a in state.alarms) {
      final next = a.nextFire(now);
      if (next == null) {
        await HesNative.cancelAlarm(a.id);
      } else {
        await HesNative.scheduleAlarm(id: a.id, at: next, label: a.label, weekdays: a.weekdays);
      }
    }
  }

  Future<void> dismissAlarm() async {
    final a = alarmRinging.value;
    alarmRinging.value = null;
    await HesNative.stopRinging();
    if (a == null) return;
    final at = DateTime.fromMillisecondsSinceEpoch((a['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch);
    announce(e.alarmDismissed('${a['id']}', lateBy: DateTime.now().difference(at)));
    changed();
    await scheduleAlarms();
    await briefing();
  }

  /// Morning briefing (after an alarm) or evening debrief.
  Future<void> briefing({bool evening = false}) async {
    final open = e.todaysDailies.where((q) => !q.completed).toList();
    final cal = await HesNative.calendarEvents(days: 1);
    final buf = StringBuffer();
    if (evening) {
      buf.write('Evening debrief. ');
      buf.write(open.isEmpty ? 'All daily quests cleared. Streak ${state.streak + 1} is safe. ' : '${open.length} daily quest${open.length == 1 ? '' : 's'} still open: ${open.map((q) => q.title).take(3).join(', ')}. You have until 4 AM. ');
    } else {
      buf.write('Good morning, ${state.profile.name}. Level ${e.level.level}, rank ${e.rank}. ');
      if (e.inPenaltyZone) buf.write('You are in the Penalty Zone. Clear the recovery quest first. ');
      buf.write('Today: ${open.map((q) => q.title).take(4).join('; ')}. ');
      if (cal.isNotEmpty) buf.write('Dungeons on your calendar: ${cal.take(3).map((c) => c['title']).join(', ')}. ');
    }
    final text = buf.toString();
    chat.add(ChatLine(false, text, source: 'briefing'));
    if (state.settings.voiceOn) await HesVoice.instance.say(text);
  }

  // ── Talking to the System ──

  Future<void> send(String text, {String? imagePath}) async {
    final t = text.trim();
    if (t.isEmpty && imagePath == null) return;
    chat.add(ChatLine(true, imagePath != null ? (t.isEmpty ? 'Scan this' : t) : t, imagePath: imagePath));
    busy.value = true;
    try {
      final history = chat.reversed.skip(1).take(8).toList().reversed.map((c) => {'role': c.fromPlayer ? 'user' : 'assistant', 'content': c.text}).toList();
      final r = await HesBrain.instance.think(t, e, history: history, imagePath: imagePath, extra: await signalsBrief());
      final results = <String>[];
      final videos = <VideoHit>[];
      final links = <WebHit>[];
      for (final a in r.actions) {
        final res = await run(a, imagePath: imagePath, videos: videos, links: links);
        if (res != null && res.isNotEmpty) results.add(res);
      }
      final reply = [if (r.reply.isNotEmpty) r.reply, ...results.where((x) => !r.reply.contains(x))].join('\n');
      chat.add(ChatLine(false, reply.isEmpty ? 'Done.' : reply, source: r.source, videos: videos, links: links, cards: r.cards));
      if (state.settings.voiceOn && r.reply.isNotEmpty) unawaited(HesVoice.instance.say(r.reply));
      changed();
      await pushGuard();
    } finally {
      busy.value = false;
    }
  }

  // ── Executing actions ──

  Future<List<AppInfo>> apps() async {
    if (_apps.isEmpty && Platform.isAndroid) {
      try {
        _apps = await InstalledApps.getInstalledApps(excludeSystemApps: false, withIcon: true);
        _apps = _apps.where((a) => a.isLaunchableApp).toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      } catch (_) {}
    }
    return _apps;
  }

  void refreshApps() => _apps = const [];

  @visibleForTesting
  set debugApps(List<AppInfo> v) => _apps = v;

  /// App name ("tiktok", "spotify") → package, using known aliases then the installed app list.
  Future<({String package, String label})?> resolveApp(String name) async {
    final n = InstantParser.cleanApp(name);
    if (n.contains('.') && !n.contains(' ')) return (package: n, label: n);
    final alias = InstantParser.appAliases[n];
    final list = await apps();
    if (alias != null) {
      final hit = list.where((a) => a.packageName == alias).firstOrNull;
      return (package: alias, label: hit?.name ?? _title(n));
    }
    final exact = list.where((a) => a.name.toLowerCase() == n).firstOrNull ?? list.where((a) => a.name.toLowerCase().startsWith(n)).firstOrNull ?? list.where((a) => a.name.toLowerCase().contains(n)).firstOrNull;
    return exact == null ? null : (package: exact.packageName, label: exact.name);
  }

  static String _title(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  /// Runs one action. Returns a short result line for the chat (or null).
  Future<String?> run(BrainAction a, {String? imagePath, List<VideoHit>? videos, List<WebHit>? links}) async {
    final eng = e;
    switch (a.type) {
      case 'log':
        announce(eng.logActivity(a.str('summary', 'Activity'), statFrom(a.str('stat'), InstantParser.statForText(a.str('summary')) ?? StatId.DSC),
            xp: a.integer('xp', 20).clamp(0, 150), coins: a.integer('coins', 10).clamp(0, 80), amount: a.dbl('amount')));
        return null;
      case 'meal':
        announce(eng.logMeal(a.str('label', 'Meal'), a.integer('calories').clamp(0, 5000), protein: a.integer('protein'), carbs: a.integer('carbs'), fat: a.integer('fat'), photoPath: imagePath), speak: false);
        final m = eng.mealsToday();
        return 'Today: ${m.calories}/${state.settings.caloriesTarget} kcal · ${m.protein}/${state.settings.proteinTarget} g protein';
      case 'quest':
        final hours = a.integer('hours');
        final q = eng.addQuest(
          title: a.str('title', 'Quest'),
          kind: questKindFrom(a.str('kind', 'side')),
          stat: statFrom(a.str('stat')),
          target: a.dbl('target', 1),
          unit: a.str('unit', 'done'),
          expiresIn: hours > 0 ? Duration(hours: hours) : null,
          source: 'ai',
        );
        announce([SystemNotice('SYSTEM // NEW QUEST', q.title.toUpperCase(), '${q.kind.name.toUpperCase()} · +${q.xp} XP · +${q.coins} coins', q.kind == QuestKind.urgent ? NoticeLevel.urgent : NoticeLevel.info)], speak: false);
        return null;
      case 'complete_quest':
        final m = a.str('match').toLowerCase();
        final q = state.quests.where((q) => !q.completed && q.title.toLowerCase().contains(m)).firstOrNull;
        if (q == null) return 'No open quest matches "$m".';
        announce(eng.completeQuest(q.id));
        return null;
      case 'daily':
        state.dailies.add(DailyTemplate(id: 'd-ai-${DateTime.now().millisecondsSinceEpoch}', title: a.str('title', 'Daily'), stat: statFrom(a.str('stat')), target: a.dbl('target', 1), unit: a.str('unit', 'done')));
        eng.event('quest', 'New daily quest from tomorrow: ${a.str('title')}');
        return 'Added to your daily quests from tomorrow.';
      case 'guard':
        final app = await resolveApp(a.str('app'));
        if (app == null) return 'I could not find "${a.str('app')}" on this phone.';
        if (essential(app.package)) return '${app.label} is essential (calls, messages, camera, settings). The System never blocks it.';
        final mode = guardModeFrom(a.str('mode', 'dailyLimit'));
        var rule = state.guardRules.where((r) => r.packageName == app.package).firstOrNull;
        if (rule == null) {
          rule = GuardRule(id: 'rule-${DateTime.now().millisecondsSinceEpoch}', packageName: app.package, label: app.label, mode: mode, dailyLimitMin: a.integer('minutes', 20));
          state.guardRules.add(rule);
        } else {
          eng.updateGuardRule(rule, enabled: true, mode: mode, dailyLimitMin: a.args['minutes'] == null ? null : a.integer('minutes'));
        }
        eng.event('guard', 'Focus Shield on ${app.label} (${rule.mode.name}${rule.mode == GuardMode.dailyLimit ? ' ${rule.dailyLimitMin} min' : ''})');
        final ok = await HesNative.accessibilityOn();
        return ok ? null : 'Turn on HES Phone Control (Accessibility) so the shield can act: System → Permissions.';
      case 'unguard':
        final app = await resolveApp(a.str('app'));
        final rule = state.guardRules.where((r) => app != null && r.packageName == app.package).firstOrNull;
        if (rule == null) return 'That app is not shielded.';
        return eng.updateGuardRule(rule, enabled: false) ?? 'Shield lifted from ${rule.label}.';
      case 'alarm':
        final days = ((a.args['days'] as List?) ?? const []).map((d) => (d as num).toInt()).where((d) => d >= 1 && d <= 7).toList();
        final al = eng.addAlarm(a.integer('hour', 7).clamp(0, 23), a.integer('minute').clamp(0, 59), weekdays: days, label: a.str('label', 'Wake up'));
        await scheduleAlarms();
        if (!await HesNative.canExactAlarm()) return 'Allow "Alarms & reminders" for HES so it rings on time: System → Permissions.';
        final next = al.nextFire(DateTime.now());
        return next == null ? null : 'Rings ${_when(next)}.';
      case 'calendar':
        final start = DateTime.tryParse(a.str('start'));
        if (start == null) return 'I need a time for that event.';
        final err = await HesNative.addCalendarEvent(title: a.str('title', 'HES'), start: start, minutes: a.integer('minutes', 30), description: 'Added by HES');
        if (err != null) return 'Calendar: $err';
        eng.event('quest', 'Calendar dungeon: ${a.str('title')} ${_when(start)}');
        if (start.difference(DateTime.now()).inHours < 36) {
          eng.addQuest(title: a.str('title'), kind: QuestKind.dungeon, stat: InstantParser.statForText(a.str('title')) ?? StatId.DSC, source: 'calendar', expiresIn: start.add(Duration(minutes: a.integer('minutes', 30) + 120)).difference(DateTime.now()));
        }
        return null;
      case 'open_app':
        final app = await resolveApp(a.str('app'));
        if (app == null) return 'I could not find "${a.str('app')}".';
        final rule = state.guardRules.where((r) => r.enabled && r.packageName == app.package).firstOrNull;
        if (rule != null && !_passActive(app.package) && (rule.mode == GuardMode.always || (rule.mode == GuardMode.untilQuestsDone && !eng.dailiesCleared))) {
          return '${app.label} is shielded. Clear your dailies or buy a pass in Guard.';
        }
        await InstalledApps.startApp(app.package);
        return null;
      case 'close_app':
        final app = await resolveApp(a.str('app'));
        if (app == null) return 'I could not find "${a.str('app')}".';
        final ok = await HesNative.closeApp(app.package);
        return ok ? null : 'Turn on HES Phone Control (Accessibility) so I can close apps.';
      case 'phone_task':
        return _phoneTask(a.str('goal'));
      case 'youtube':
        try {
          videos?.addAll(await SearchTools.youtube(a.str('query')));
          return videos == null || videos.isEmpty ? 'No videos found.' : null;
        } catch (_) {
          await launchUrl(Uri.https('www.youtube.com', '/results', {'search_query': a.str('query')}), mode: LaunchMode.externalApplication);
          return null;
        }
      case 'web_search':
        try {
          links?.addAll(await SearchTools.web(a.str('query')));
          return links == null || links.isEmpty ? 'No results.' : null;
        } catch (err) {
          return 'Search failed: $err';
        }
      case 'block_site':
        final msg = eng.blockSite(a.str('site'));
        await pushGuard();
        return msg;
      case 'unblock_site':
        // The AI may lift the player's own sites, never the adult list (that is the 24-hour switch in Guard).
        final msg = eng.unblockSite(a.str('site'));
        await pushGuard();
        return msg;
      case 'remember':
        final f = a.str('fact').trim();
        if (f.isNotEmpty && !state.facts.contains(f)) state.facts.add(f);
        return null;
      case 'addon':
        try {
          final f = Addons(eng).forge(a.args);
          announce([SystemNotice('SYSTEM // EVOLUTION', f.created ? 'NEW ADDON INSTALLED' : 'ADDON EVOLVED', '${f.addon['name']}${f.created ? '' : ' (v${f.addon['version']})'}', NoticeLevel.gold)]);
          unawaited(autofillAddons(fresh: true));
          return f.created ? '${f.addon['name']} is installed: System → Addons.' : '${f.addon['name']} updated.';
        } catch (err) {
          return '$err'.replaceFirst('Bad state: ', '');
        }
      case 'track':
        final addon = Addons(eng).find(a.str('addon'));
        if (addon == null) return 'No addon called "${a.str('addon')}". Ask me to make one.';
        try {
          final line = Addons(eng).log(addon, ((a.args['values'] as Map?) ?? const {}).cast<String, dynamic>(), note: a.str('note'));
          announce(Addons(eng).runRules('log', only: addon), speak: false);
          return line;
        } catch (err) {
          return '$err'.replaceFirst('Invalid argument(s): ', '');
        }
    }
    return null;
  }

  /// Apps the System never shields or hides: calling, messaging, camera, settings, clock, emergency.
  static bool essential(String pkg) {
    const exact = {'com.android.settings', 'com.google.android.dialer', 'com.android.dialer', 'com.android.phone', 'com.android.contacts', 'com.google.android.contacts', 'com.google.android.apps.messaging', 'com.android.mms', 'com.samsung.android.messaging', 'com.android.camera', 'com.android.camera2', 'com.google.android.GoogleCamera', 'com.sec.android.app.camera', 'com.google.android.deskclock', 'com.android.deskclock', 'com.android.emergency', 'com.samsung.android.dialer', 'com.samsung.android.app.contacts', 'com.assimilis.hes'};
    if (exact.contains(pkg)) return true;
    final p = pkg.toLowerCase();
    return p.contains('dialer') || p.contains('.camera') || p.contains('emergency') || p.contains('messaging') || p.endsWith('.mms') || p.contains('incallui') || p.contains('contacts') || p.contains('deskclock') || p.contains('settings') || p == 'com.android.phone';
  }

  /// Whether the home screen shows a shielded app as locked right now (and why).
  String? lockReason(String pkg, int usedMin) {
    final r = state.guardRules.where((r) => r.enabled && r.packageName == pkg).firstOrNull;
    if (r == null || _passActive(pkg) || essential(pkg)) return null;
    final eng = e;
    switch (r.mode) {
      case GuardMode.always:
        return 'Shielded';
      case GuardMode.untilQuestsDone:
        return eng.dailiesCleared ? null : 'Clear your dailies';
      case GuardMode.bedtime:
        final now = DateTime.now();
        int m(String hm) {
          final p = hm.split(':');
          return (int.tryParse(p[0]) ?? 0) * 60 + (int.tryParse(p.length > 1 ? p[1] : '0') ?? 0);
        }
        final t = now.hour * 60 + now.minute, a = m(r.bedtimeStart), b = m(r.bedtimeEnd);
        final inside = a <= b ? (t >= a && t < b) : (t >= a || t < b);
        return inside ? 'Bedtime' : null;
      case GuardMode.dailyLimit:
        final limit = eng.inPenaltyZone ? r.dailyLimitMin ~/ 2 : r.dailyLimitMin;
        return usedMin >= limit ? 'Limit reached' : null;
    }
  }

  bool _passActive(String pkg) => (passes[pkg] ?? 0) > DateTime.now().millisecondsSinceEpoch;

  String? buyPass(GuardRule r) {
    final err = e.buyGuardPass(r);
    if (err == null) {
      passes[r.packageName] = DateTime.now().add(const Duration(minutes: 15)).millisecondsSinceEpoch;
      changed();
      pushGuard();
    }
    return err;
  }

  static String _when(DateTime t) {
    final now = DateTime.now();
    final day = DateTime(t.year, t.month, t.day).difference(DateTime(now.year, now.month, now.day)).inDays;
    final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return day == 0 ? 'today at $hm' : day == 1 ? 'tomorrow at $hm' : 'on ${t.day}/${t.month} at $hm';
  }

  Future<String> _phoneTask(String goal) async {
    if (goal.isEmpty) return 'What should I do on the phone?';
    if (!await HesNative.accessibilityOn()) return 'Turn on HES Phone Control (Accessibility) first: System → Permissions.';
    final ai = AiService();
    await ai.init();
    final ex = TaskExecutor(
      aiService: ai,
      screenService: ScreenAutomationService(),
      appLauncher: AppLauncherService(),
      shizukuService: ShizukuService(),
      onProgress: (m) => syncStatus.value = m,
    );
    e.event('system', 'Phone task: $goal');
    return ex.executeTask(goal);
  }

  // ── Phone signals ──

  /// The last week from the phone's usage log, cached for 15 minutes (reading it costs a few hundred ms).
  Future<List<DaySignals>> phoneSignals({bool fresh = false}) async {
    if (!fresh && _signals != null && DateTime.now().difference(_signalsAt).inMinutes < 15) return _signals!;
    final raw = await HesNative.phoneSignals(days: 7);
    _signalsAt = DateTime.now();
    return _signals = raw.map(DaySignals.fromMap).toList();
  }

  /// A few lines for the brain: the last nights and days as facts (empty without Usage Access).
  Future<String> signalsBrief() async {
    try {
      final days = await phoneSignals();
      if (days.isEmpty) return '';
      final facts = SignalDigest.facts(days);
      final last = days.last;
      return '\nPHONE SIGNALS (from the phone, last ${days.length} days):\n'
          'Last night: ${last.sleepMin == null ? 'no clear sleep stretch' : '${SignalDigest.hm(last.sleepMin!)} phone-down (${SignalDigest.clock(last.sleepStart)}→${SignalDigest.clock(last.sleepEnd)})'}, '
          '${last.nightMin} min on the phone 00:00–05:00. Today so far: ${SignalDigest.hm(last.screenMin)} screen, ${last.pickups} pickups.\n'
          '${facts.map((f) => '- $f').join('\n')}';
    } catch (_) {
      return '';
    }
  }

  List<DaySignals>? _signals;
  DateTime _signalsAt = DateTime(2000);

  // ── Snapshot sync ──

  Future<void> autoSync() async {
    final every = state.settings.syncEveryHours;
    if (every <= 0 || !await HermesLink.instance.configured) return;
    if (DateTime.now().millisecondsSinceEpoch - state.lastSnapshotAt < every * 3600000) return;
    await syncNow(quiet: true);
  }

  /// Builds today's folder, keeps a copy on the phone, then delivers every undelivered folder to Assimilis.
  Future<String> syncNow({bool quiet = false}) async {
    if (_syncing) return syncStatus.value = 'A send is already running.';
    _syncing = true;
    try {
      final usage = await HesNative.usageToday();
      final labels = {for (final a in await apps()) a.packageName: a.name};
      final snap = HesSnapshot.build(e, since: state.lastSnapshotAt, screenMinutes: usage, appLabels: labels, signals: await phoneSignals());
      await snap.addPhotos(state, since: state.lastSnapshotAt);
      await snap.saveLocally();
      state.lastSnapshotAt = DateTime.now().millisecondsSinceEpoch;
      e.event('sync', 'Snapshot ${snap.folder} saved');
      changed();
      if (!await HermesLink.instance.configured) {
        return syncStatus.value = 'Saved ${snap.folder} on the phone. Pair your Assimilis to send it.';
      }
      var sent = 0;
      for (final d in await HesSnapshot.pending()) {
        final s = await HesSnapshot.load(d);
        await s.sendToAssimilis(localPath: d.path);
        await HesSnapshot.markSent(d.path);
        sent++;
      }
      return syncStatus.value = 'Sent $sent folder${sent == 1 ? '' : 's'} to Assimilis (workspace/HES).';
    } catch (err) {
      final msg = 'Kept on the phone; will retry: ${'$err'.replaceFirst('Exception: ', '')}';
      if (!quiet) debugPrint('[HES sync] $err');
      return syncStatus.value = msg;
    } finally {
      _syncing = false;
    }
  }

  bool _syncing = false;

  Future<File> exportZip() async {
    final snap = HesSnapshot.build(e, since: 0, screenMinutes: await HesNative.usageToday());
    final f = File('${(await getTemporaryDirectory()).path}/hes-${HesSnapshot.stamp(DateTime.now())}.zip');
    await f.writeAsBytes(snap.zip());
    return f;
  }

  // ── Updates & backup ──

  final update = Rxn<HesRelease>();
  final updateStep = UpdateStep.idle.obs;
  final updateProgress = 0.0.obs;
  final updateStatus = ''.obs;
  File? _apk;

  /// Asks GitHub for a newer HES (once every 20 hours unless [force]); tells the player once per new build.
  Future<HesRelease?> checkUpdate({bool force = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (updateStep.value == UpdateStep.checking || updateStep.value == UpdateStep.downloading) return update.value;
    if (!force && now - state.updateCheckedAt < const Duration(hours: 20).inMilliseconds) return update.value;
    updateStep.value = UpdateStep.checking;
    state.updateCheckedAt = now;
    try {
      final r = await HesUpdater.latest();
      final mine = await HesUpdater.installedCode();
      update.value = r != null && HesUpdater.isNewer(r, mine) ? r : null;
      updateStatus.value = update.value == null ? 'HES is up to date (${await HesUpdater.installedVersion()}).' : 'HES ${r!.label} is ready to install.';
      if (update.value != null && r!.build > state.updateNotified) {
        state.updateNotified = r.build;
        announce([
          SystemNotice('SYSTEM UPDATE', 'NEW VERSION AVAILABLE', 'HES ${r.label} is out. System → Updates installs it in place: your level, quests and addons stay.', NoticeLevel.gold),
        ], speak: false);
      }
      changed();
      updateStep.value = UpdateStep.idle;
      return update.value;
    } catch (err) {
      changed();
      updateStatus.value = 'Could not check for updates: ${'$err'.replaceFirst('HttpException: ', '')}';
      updateStep.value = UpdateStep.failed;
      return null;
    }
  }

  /// Saves a backup, downloads the update, checks its signing key, then opens Android's installer.
  Future<void> installUpdate() async {
    final r = update.value ?? await checkUpdate(force: true);
    if (r == null) return;
    try {
      await backupToDownloads(quiet: true);
      updateStep.value = UpdateStep.downloading;
      updateProgress.value = 0;
      updateStatus.value = 'Downloading ${r.label}…';
      final apk = _apk = await HesUpdater.download(r, progress: (p) => updateProgress.value = p);
      if (await HesUpdater.sameSigner(apk) == 'no') {
        updateStep.value = UpdateStep.newKey;
        updateStatus.value = 'This build is signed with a different key than the HES on this phone, so Android cannot update it in place. '
            'A backup is in Downloads: uninstall HES, install the new APK, then RESTORE in System → Updates.';
        return;
      }
      await _openInstaller(apk);
    } catch (err) {
      updateStep.value = UpdateStep.failed;
      updateStatus.value = 'Update failed: $err';
    }
  }

  Future<void> _openInstaller(File apk) async {
    updateStep.value = UpdateStep.installing;
    final res = await HesUpdater.install(apk);
    if (res == 'needs_permission') {
      updateStep.value = UpdateStep.needsPermission;
      updateStatus.value = 'Allow "Install unknown apps" for HES, then come back and tap INSTALL again.';
    } else {
      updateStep.value = UpdateStep.ready;
      updateStatus.value = 'Android is installing ${update.value?.label ?? 'the update'}. Tap UPDATE on its screen.';
    }
  }

  /// Opens the installer for the APK already downloaded (after the permission screen), or starts over.
  Future<void> retryInstall() async {
    final apk = _apk;
    if (apk != null && await apk.exists()) return _openInstaller(apk);
    return installUpdate();
  }

  static const _files = MethodChannel('com.aichat.ai_chat/model_import');

  /// The whole System as one JSON file (level, quests, addons, settings...). Photos stay where they are.
  Future<File> backupFile() async {
    await saveNow();
    final t = DateTime.now();
    final f = File('${(await getTemporaryDirectory()).path}/HES-backup-${HesSnapshot.stamp(t)}.json');
    await f.writeAsString(backupJson(state, t));
    return f;
  }

  static String backupJson(HesState s, DateTime at) => jsonEncode({'hesBackup': 1, 'savedAt': at.toIso8601String(), 'state': s.toJson()});

  /// Saves a backup into the phone's Downloads folder, where it survives uninstalling HES.
  Future<String> backupToDownloads({bool quiet = false}) async {
    try {
      final f = await backupFile();
      final name = f.uri.pathSegments.last;
      await _files.invokeMethod<String>('saveToDownloads', {'path': f.path, 'name': name});
      final msg = 'Backup saved to Downloads/$name';
      if (!quiet) {
        e.event('backup', msg);
        changed();
      }
      return msg;
    } catch (err) {
      return 'Backup failed: $err';
    }
  }

  /// Pure: reads a backup (or a bare hes_state.json). Throws FormatException when it is not one.
  static HesState parseBackup(String text) {
    final Object? j;
    try {
      j = jsonDecode(text);
    } catch (_) {
      throw const FormatException('That file is not a HES backup.');
    }
    final raw = j is Map && j['hesBackup'] != null ? j['state'] : j;
    if (raw is! Map || raw['profile'] is! Map) throw const FormatException('That file is not a HES backup.');
    return HesState.fromJson(raw.cast<String, dynamic>());
  }

  /// Replaces the whole System with a backup. The current state is kept next to it, just in case.
  Future<String> restore(String text) async {
    final back = parseBackup(text);
    final f = _file;
    if (f != null && await f.exists()) await f.copy('${f.path}.before-restore-${DateTime.now().millisecondsSinceEpoch}');
    state = back;
    e.rollover();
    e.event('backup', 'Restored from a backup');
    await saveNow();
    changed();
    unawaited(reconcile());
    final n = state.addons.length;
    return 'Restored ${state.profile.name}: level ${e.level.level}, ${state.quests.where((q) => !q.completed).length} open quests, $n addon${n == 1 ? '' : 's'}.';
  }

  // ── Addons: phone data, suggestions, screen powers ──

  /// Fills every addon's `auto` fields from the phone (sleep, screen time, an app's minutes...).
  Future<int> autofillAddons({bool fresh = false}) async {
    if (!state.addons.any((a) => ((a['fields'] as List?) ?? const []).any((f) => f is Map && f['auto'] != null))) return 0;
    try {
      final days = await phoneSignals(fresh: fresh);
      final labels = {for (final a in await apps()) a.packageName: a.name};
      final n = Addons(e).autofill(days, labels: labels);
      if (n > 0) changed();
      return n;
    } catch (_) {
      return 0;
    }
  }

  final suggesting = false.obs;

  /// "What should I add?": the AI designs up to 3 addons from the player's data; the phone's own numbers fill in
  /// when no AI is reachable. They wait in System → Addons for INSTALL / NO THANKS.
  Future<String> suggestAddons() async {
    if (suggesting.value) return 'Already thinking…';
    suggesting.value = true;
    try {
      var days = const <DaySignals>[];
      try {
        days = await phoneSignals(fresh: true);
      } catch (_) {}
      final labels = {for (final a in await apps()) a.packageName: a.name};
      var n = 0;
      final brief = '${GameMaster(e).brief(days, appLabels: labels)}\n'
          'TASK: the player opened Addons and asked what would help. Design up to 3 NEW addons (only "addon" moves) from their data, goals, '
          'quests and what they log, that they do not have and did not decline. Anything useful counts: trackers, planners, timers, '
          'checklists, calculators, flashcards (an "html" screen with hesSave for its data). Fill fields from the phone with "auto" where it can, '
          'add a goal and an automation ("rules") when a reminder helps, and put the numbers that justify it in "why". Reply with one line.';
      final r = await HesBrain.instance.review(await GameMaster.role(), brief);
      for (final a in (r?.actions ?? const <BrainAction>[]).where((a) => a.type == 'addon').take(3)) {
        if (Addons(e).suggest(a.args, why: a.str('why'), from: 'ai') != null) n++;
      }
      for (final d in Addons(e).fromData(days, labels: labels)) {
        if (n >= 3) break;
        if (Addons(e).suggest(d.design, why: d.why, from: 'phone data') != null) n++;
      }
      changed();
      if (n == 0) return r == null ? 'No AI reachable and nothing in your phone data stands out yet. Tell the Core what you want.' : 'Nothing new to suggest right now. Tell the Core what you want to track or build.';
      return '$n suggestion${n == 1 ? '' : 's'} ready.';
    } finally {
      suggesting.value = false;
    }
  }

  String installSuggestion(String id) {
    final f = Addons(e).install(id);
    announce([SystemNotice('SYSTEM // EVOLUTION', f.created ? 'NEW ADDON INSTALLED' : 'ADDON EVOLVED', '${f.addon['name']}', NoticeLevel.gold)], speak: false);
    changed();
    unawaited(autofillAddons(fresh: true));
    return f.created ? '${f.addon['name']} installed.' : '${f.addon['name']} upgraded.';
  }

  void declineSuggestion(String id) {
    Addons(e).decline(id);
    changed();
  }

  /// Logs from a form or a custom screen, then runs that addon's "after a log" automations.
  String addonLog(Map<String, dynamic> addon, Map<String, dynamic> values, {String note = ''}) {
    final line = Addons(e).log(addon, values, note: note);
    announce(Addons(e).runRules('log', only: addon), speak: false);
    changed();
    return line;
  }

  /// A custom screen asking the AI something (a meal idea, a plan for today...). 20 a day per addon.
  Future<String> addonAsk(Map<String, dynamic> addon, String question) async {
    final q = question.trim();
    if (q.isEmpty) return '';
    if (!Addons(e).spend(addon, 'ask')) return 'This addon asked ${Addons.screenLimits['ask']} questions today. Try again tomorrow.';
    changed();
    final data = Addons(e).bridgeData(addon, phone: _signals ?? const [], labels: {for (final a in _apps) a.packageName: a.name});
    var json = jsonEncode(data);
    if (json.length > 8000) json = json.substring(0, 8000);
    final role = 'You answer a question from the "${addon['name']}" addon screen inside HES, the player\'s Life OS. '
        'Use the data given. Answer with one JSON object: {"reply":"plain text the screen shows, at most 1200 characters","actions":[]}.';
    final r = await HesBrain.instance.review(role, 'ADDON: ${addon['name']} — ${addon['description'] ?? ''}\nDATA: $json\nQUESTION: ${q.length > 600 ? q.substring(0, 600) : q}');
    final reply = r?.reply.trim() ?? '';
    if (reply.isEmpty) return 'No AI reachable right now. Pair Assimilis or sign in to ChatGPT in Brain & Voice.';
    return reply.length > 1200 ? reply.substring(0, 1200) : reply;
  }

  /// What a custom screen gets: its addon's data, its storage, the player and the last week of phone data.
  Future<Map<String, dynamic>> addonBridge(Map<String, dynamic> addon) async {
    var days = const <DaySignals>[];
    try {
      days = await phoneSignals();
    } catch (_) {}
    final labels = {for (final a in await apps()) a.packageName: a.name};
    return Addons(e).bridgeData(addon, phone: days, labels: labels);
  }
}
