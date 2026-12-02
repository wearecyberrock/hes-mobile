import 'dart:async';

import 'package:flutter/material.dart';

import '../hub/brand.dart';
import '../hub/hud.dart';
import '../links/hermes_link.dart';
import 'hes_alerts.dart';
import 'hes_engine.dart';
import 'hes_onboarding.dart';
import 'hes_store.dart';

/// HES: Human Efficiency System, synced with Assimilis V2.
/// Tabs: Status · Quests · Calendar · Alerts · Modules · Abilities · Money · Log · Evolution · Settings.
class HesView extends StatefulWidget {
  final VoidCallback? onOpenConnection;
  const HesView({super.key, this.onOpenConnection});
  @override
  State<HesView> createState() => HesViewState();
}

class HesViewState extends State<HesView> with WidgetsBindingObserver {
  final _store = HesStore.instance;
  final _link = HermesLink.instance;

  HesState? _s;
  String _title = 'Novice';
  List<Map<String, dynamic>> _quests = [];
  List<Map<String, dynamic>> _modules = [];
  List<Map<String, dynamic>> _events = [];
  Map<String, dynamic>? _calendar;
  DateTime _calStart = DateTime.now();
  Map<String, dynamic>? _money;
  String _moneyMonth = DateTime.now().toIso8601String().substring(0, 7);
  Map<String, dynamic> _settings = {};

  final _log = TextEditingController();
  final _remText = TextEditingController();
  final _remDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
  final _remTime = TextEditingController(text: '09:00');
  final _moneyAmt = TextEditingController();
  final _moneyMerchant = TextEditingController();
  final _moneyCategory = TextEditingController();
  String _moneyDir = 'expense';

  final _wakeCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();

  String? _toast;
  bool _logging = false;
  String _tab = 'status';

  static const tabs = {
    'status': Icons.radar_rounded,
    'quests': Icons.flag_rounded,
    'calendar': Icons.calendar_month_rounded,
    'alerts': Icons.notifications_active_rounded,
    'modules': Icons.tune_rounded,
    'abilities': Icons.auto_awesome_rounded,
    'money': Icons.account_balance_wallet_rounded,
    'log': Icons.list_alt_rounded,
    'evolution': Icons.timeline_rounded,
    'settings': Icons.settings_rounded,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HesAlerts.instance.startForegroundPolling(() => context);
    refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HesAlerts.instance.stopForegroundPolling();
    _log.dispose();
    _remText.dispose();
    _remDate.dispose();
    _remTime.dispose();
    _moneyAmt.dispose();
    _moneyMerchant.dispose();
    _moneyCategory.dispose();
    _wakeCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(refresh());
    }
  }

  Future<void> refresh() async {
    final s = await _store.state();
    final q = await _store.quests();
    final t = await _store.title();
    final mods = await _store.fetchModules();
    await _store.fetchAbilities();
    final evs = await _store.fetchEvents();
    final sets = await _store.fetchSettings();
    if (_wakeCtrl.text.isEmpty) _wakeCtrl.text = '${sets['wake_time'] ?? '06:30'}';
    if (_emailCtrl.text.isEmpty && sets['alarm_email'] != null) _emailCtrl.text = '${sets['alarm_email']}';

    if (mounted) {
      setState(() {
        _s = s;
        _quests = q;
        _title = t;
        _modules = mods;
        _events = evs;
        _settings = sets;
      });
      await HesAlerts.instance.syncPings(context: context);
      if (mounted) setState(() {});
    }

    if (_tab == 'calendar') await _loadCalendar();
    if (_tab == 'money') await _loadMoney();
  }

  Future<void> _loadCalendar() async {
    final start = _calStart.toIso8601String().substring(0, 10);
    final c = await _store.fetchCalendar(startDate: start, days: 7);
    if (mounted) setState(() => _calendar = c);
  }

  Future<void> _loadMoney() async {
    final m = await _store.fetchMoney(month: _moneyMonth);
    if (mounted) setState(() => _money = m);
  }

  Future<void> _openOnboarding({bool reassess = false}) async {
    final msg = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => HesOnboardingScreen(reassess: reassess)),
    );
    if (msg != null && mounted) {
      setState(() => _toast = msg);
      await refresh();
    }
  }

  Future<void> _quickLog() async {
    final t = _log.text.trim();
    if (t.isEmpty || _logging) return;
    setState(() {
      _logging = true;
      _toast = 'Logging...';
    });
    try {
      final r = await _store.quickLog(
        t,
        onProgress: (status) {
          if (mounted) setState(() => _toast = status);
        },
      );
      _log.clear();
      if (mounted) {
        setState(() => _toast = r ?? 'No tracker matched "$t". Try "30 pushups" or "studied 45 min".');
      }
      await refresh();
    } finally {
      if (mounted) setState(() => _logging = false);
    }
  }

  void _selectTab(String tab) {
    setState(() => _tab = tab);
    if (tab == 'calendar' && _calendar == null) unawaited(_loadCalendar());
    if (tab == 'money' && _money == null) unawaited(_loadMoney());
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return HudScaffold(
      title: 'HES',
      subtitle: 'HUMAN EFFICIENCY SYSTEM',
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              _connectionBanner(),
              if (_store.needsServerOnboarding) _onboardingBanner(),
              SizedBox(
                height: 46,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                  children: [
                    for (final e in tabs.entries)
                      HudChip(e.key, icon: e.value, selected: _tab == e.key, onTap: () => _selectTab(e.key)),
                  ],
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: refresh,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 88),
                    children: switch (_tab) {
                      'quests' => _questsTab(),
                      'calendar' => _calendarTab(),
                      'alerts' => _alertsTab(),
                      'modules' => _modulesTab(),
                      'abilities' => _abilitiesTab(s),
                      'money' => _moneyTab(),
                      'log' => _logTab(),
                      'evolution' => _evolutionTab(s),
                      'settings' => _settingsTab(),
                      _ => _statusTab(s),
                    },
                  ),
                ),
              ),
            ]),
    );
  }

  Widget _connectionBanner() {
    return ValueListenableBuilder<ConnectionSnapshot>(
      valueListenable: _link.status,
      builder: (_, snap, _) {
        return ValueListenableBuilder<int>(
          valueListenable: _store.pendingQueueCount,
          builder: (_, pending, _) {
            final (Color col, IconData icon, String text) = switch (snap.kind) {
              ConnectionStateKind.connected => (
                  AssimilisBrand.mint,
                  Icons.cloud_done_rounded,
                  snap.displayName != null ? 'SYNCED · ${snap.displayName}' : 'SYNCED WITH ASSIMILIS V2',
                ),
              ConnectionStateKind.connecting => (
                  AssimilisBrand.violetSoft,
                  Icons.sync_rounded,
                  'CONNECTING TO ASSIMILIS V2...',
                ),
              ConnectionStateKind.authError => (
                  AssimilisBrand.red,
                  Icons.lock_outline_rounded,
                  'AUTH ERROR · ${snap.message ?? 'Tap to sign in again'}',
                ),
              ConnectionStateKind.serverError => (
                  AssimilisBrand.amber,
                  Icons.warning_amber_rounded,
                  'SERVER ERROR · ${snap.message ?? 'Tap to inspect'}',
                ),
              ConnectionStateKind.offline => (
                  AssimilisBrand.amber,
                  Icons.cloud_off_rounded,
                  'OFFLINE · LOCAL REPLAY ACTIVE',
                ),
              ConnectionStateKind.unconfigured => (
                  AssimilisBrand.muted,
                  Icons.link_off_rounded,
                  'LOCAL MODE · TAP TO LINK ASSIMILIS V2',
                ),
            };
            return InkWell(
              onTap: widget.onOpenConnection,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: col.withValues(alpha: 0.1),
                  border: Border(bottom: BorderSide(color: col.withValues(alpha: 0.35))),
                ),
                child: Row(
                  children: [
                    Icon(icon, size: 14, color: col),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        text,
                        overflow: TextOverflow.ellipsis,
                        style: AssimilisBrand.label(10, color: col, w: FontWeight.w700),
                      ),
                    ),
                    if (pending > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          border: Border.all(color: AssimilisBrand.amber),
                          color: AssimilisBrand.amber.withValues(alpha: 0.15),
                        ),
                        child: Text('$pending QUEUED', style: AssimilisBrand.label(9, color: AssimilisBrand.amber)),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _onboardingBanner() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
      child: HudPanel(
        accent: AssimilisBrand.violetSoft,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        onTap: () => _openOnboarding(reassess: false),
        child: Row(children: [
          const Icon(Icons.auto_fix_high_rounded, color: AssimilisBrand.violetSoft, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Assimilis V2 requires initial HES calibration. Tap to complete onboarding.',
              style: AssimilisBrand.body(12, color: AssimilisBrand.text),
            ),
          ),
          Text('START', style: AssimilisBrand.label(11, color: AssimilisBrand.violetSoft)),
        ]),
      ),
    );
  }

  // ---------------- Status
  List<Widget> _statusTab(HesState s) {
    final open = _quests.where((q) => q['claimed'] != true).length;
    return [
      HudPanel(
        title: 'Status',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _kv('Title', '[$_title]', AssimilisBrand.violetSoft),
                _kv('Class', s.className, AssimilisBrand.text),
                const SizedBox(height: 8),
                Text('LEVEL', style: AssimilisBrand.label(10)),
                Text('${s.level}',
                    style: AssimilisBrand.display(40, w: FontWeight.w800)
                        .copyWith(shadows: [const Shadow(color: AssimilisBrand.violet, blurRadius: 16)])),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('RANK', style: AssimilisBrand.label(10)),
              const SizedBox(height: 4),
              RankBadge(s.rankName, size: 60),
              const SizedBox(height: 10),
              _right('Total power', s.powerValue.toStringAsFixed(1)),
              _right('Coins', '${s.coins}'),
              _right('AP', '${s.ap}'),
            ]),
          ]),
          const SizedBox(height: 8),
          HudBar(s.xpNext == 0 ? 0 : s.xp / s.xpNext, height: 8),
          const SizedBox(height: 4),
          Text('XP ${s.xp} / ${s.xpNext}', style: AssimilisBrand.label(11)),
          const Divider(height: 22),
          Row(children: [
            Expanded(
              child: Text("TODAY'S QUESTS ${_quests.length - open} / ${_quests.length}",
                  style: AssimilisBrand.label(11, color: AssimilisBrand.text)),
            ),
            OutlinedButton(onPressed: () => _selectTab('quests'), child: const Text('Open quests')),
          ]),
        ]),
      ),
      const SizedBox(height: 12),
      _quickLogBox(),
      for (final b in _store.data!.branches) ...[
        const SizedBox(height: 12),
        _branch(b, s),
      ],
    ];
  }

  Widget _branch(Map b, HesState s) {
    final stats = (b['stats'] as List).where((st) => s.assessed.contains(st['id'])).toList();
    if (stats.isEmpty) return const SizedBox.shrink();
    final values = [for (final st in stats) s.stats[st['id']] ?? 0.0];
    final avg = values.reduce((a, b) => a + b) / values.length;
    final r = rank(avg);
    return HudPanel(
      title: '${b['name']}',
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(border: Border.all(color: AssimilisBrand.rankColor(r))),
        child: Text(r, style: AssimilisBrand.label(12, color: AssimilisBrand.rankColor(r))),
      ),
      child: Column(children: [
        if (stats.length >= 3)
          Center(
            child: RadarChart(
              labels: [for (final st in stats) '${st['name']}'],
              values: values,
              max: [25.0, ...values.map((v) => v * 1.25)].reduce((a, b) => a > b ? a : b),
              size: 230,
            ),
          ),
        for (var i = 0; i < stats.length; i++) _statRow(stats[i], values[i], s.caps[stats[i]['id']] ?? 100),
      ]),
    );
  }

  Widget _statRow(Map st, double v, double cap) {
    final r = rank(v);
    final col = AssimilisBrand.rankColor(r);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        SizedBox(width: 40, child: Text('${st['short']}', style: AssimilisBrand.label(11, color: AssimilisBrand.text))),
        Expanded(child: HudBar(v / cap, color: col, height: 5)),
        SizedBox(
            width: 46,
            child: Text(v.toStringAsFixed(1),
                textAlign: TextAlign.right, style: AssimilisBrand.label(11, color: AssimilisBrand.text))),
        SizedBox(
            width: 36,
            child: Text(r, textAlign: TextAlign.right, style: AssimilisBrand.label(11, color: col, w: FontWeight.w800))),
      ]),
    );
  }

  Widget _quickLogBox() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          controller: _log,
          style: AssimilisBrand.body(14),
          enabled: !_logging,
          onSubmitted: (_) => _quickLog(),
          decoration: InputDecoration(
            hintText: 'Quick log: "30 pushups", "studied 45 min", "slept 7 h"',
            prefixIcon: const Icon(Icons.bolt_rounded, color: AssimilisBrand.violet),
            suffixIcon: _logging
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : IconButton(
                    onPressed: _quickLog, icon: const Icon(Icons.send_rounded, color: AssimilisBrand.violet)),
          ),
        ),
        if (_toast != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('[SYSTEM] $_toast', style: AssimilisBrand.label(11, color: AssimilisBrand.mint)),
          ),
      ]);

  Widget _kv(String k, String v, Color c) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(children: [
          SizedBox(width: 56, child: Text(k.toUpperCase(), style: AssimilisBrand.label(10))),
          Flexible(child: Text(v, style: AssimilisBrand.body(14, color: c, w: FontWeight.w600))),
        ]),
      );

  Widget _right(String k, String v) => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(k.toUpperCase(), style: AssimilisBrand.label(10)),
          const SizedBox(width: 8),
          SizedBox(
              width: 56,
              child: Text(v,
                  textAlign: TextAlign.right,
                  style: AssimilisBrand.label(13, color: AssimilisBrand.text, w: FontWeight.w700))),
        ]),
      );

  // ---------------- Quests
  List<Widget> _questsTab() => [
        const HudHeader('Daily quests'),
        for (final q in _quests) _questTile(q),
        if (_quests.isEmpty) const HudNote('No quests. Pick trackers in MODULES.'),
        const SizedBox(height: 12),
        _quickLogBox(),
      ];

  Widget _questTile(Map<String, dynamic> q) {
    final target = ((q['target'] ?? 1) as num).toDouble();
    final progress = ((q['done'] ?? 0) as num).toDouble();
    final done = progress >= target;
    final claimed = q['claimed'] == true;
    final isServer = q['server'] == true;
    final canComplete = !claimed && (done || isServer);
    final col = claimed
        ? AssimilisBrand.green
        : done
            ? AssimilisBrand.violet
            : AssimilisBrand.faint;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: HudPanel(
        accent: col,
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(claimed ? Icons.verified_rounded : done ? Icons.check_circle_outline : Icons.radio_button_unchecked,
                color: col),
            const SizedBox(width: 10),
            Expanded(child: Text('${q['title']}', style: AssimilisBrand.body(14, w: FontWeight.w600))),
            if (!claimed)
              TextButton(
                onPressed: canComplete
                    ? () async {
                        final r = await _store.claim(q);
                        setState(() => _toast = r);
                        await refresh();
                      }
                    : null,
                child: Text(
                  canComplete ? (isServer ? 'DONE' : 'CLAIM') : '+${q['xp'] ?? 20} XP',
                  style: AssimilisBrand.label(11, color: canComplete ? AssimilisBrand.violetSoft : AssimilisBrand.faint),
                ),
              ),
          ]),
          const SizedBox(height: 6),
          HudBar(target <= 0 ? 0 : progress / target, color: col, height: 4),
          const SizedBox(height: 4),
          Text('${progress.toStringAsFixed(0)} / ${target.toStringAsFixed(0)} ${q['unit'] ?? ''}',
              style: AssimilisBrand.label(10)),
        ]),
      ),
    );
  }

  // ---------------- Calendar
  List<Widget> _calendarTab() {
    final days = (_calendar?['days'] as List? ?? const []).cast<Map>();
    final startLabel = _calStart.toIso8601String().substring(0, 10);
    return [
      HudHeader(
        'Calendar (7 days)',
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            icon: const Icon(Icons.chevron_left_rounded, size: 20),
            onPressed: () {
              setState(() => _calStart = _calStart.subtract(const Duration(days: 7)));
              unawaited(_loadCalendar());
            },
          ),
          Text(startLabel, style: AssimilisBrand.label(10)),
          IconButton(
            icon: const Icon(Icons.chevron_right_rounded, size: 20),
            onPressed: () {
              setState(() => _calStart = _calStart.add(const Duration(days: 7)));
              unawaited(_loadCalendar());
            },
          ),
        ]),
      ),
      if (!_link.status.value.isConnected)
        const HudNote('Connect to Assimilis V2 to view your live HES calendar.')
      else if (_calendar == null)
        const HudNote('Loading calendar...')
      else if (days.isEmpty)
        const HudNote('No calendar blocks for this week.')
      else
        for (final day in days)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: HudPanel(
              title: '${day['date'] ?? day['day'] ?? 'Day'}',
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in ((day['blocks'] ?? day['items'] ?? day['events'] ?? const []) as List))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(children: [
                        Text('${(item as Map)['time'] ?? item['start'] ?? '·'}',
                            style: AssimilisBrand.label(10, color: AssimilisBrand.violetSoft)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text('${item['title'] ?? item['summary'] ?? item['text'] ?? item['module'] ?? ''}',
                              style: AssimilisBrand.body(13)),
                        ),
                      ]),
                    ),
                  if (((day['blocks'] ?? day['items'] ?? day['events'] ?? const []) as List).isEmpty)
                    Text('No scheduled items.', style: AssimilisBrand.body(12, color: AssimilisBrand.faint)),
                ],
              ),
            ),
          ),
    ];
  }

  // ---------------- Alerts & Reminders
  List<Widget> _alertsTab() {
    final payload = HesAlerts.instance.lastPayload;
    final alarms = (payload['alarms'] as List? ?? const []).cast<Map>();
    final reminders = (payload['reminders'] as List? ?? const []).cast<Map>();
    return [
      HudHeader(
        'Active alarms',
        color: AssimilisBrand.red,
        trailing: TextButton(
          onPressed: _link.status.value.isConnected
              ? () async {
                  try {
                    final msg = await _store.sendTestAlert();
                    if (mounted) setState(() => _toast = msg);
                    await HesAlerts.instance.syncPings(context: context);
                    if (mounted) setState(() {});
                  } catch (e) {
                    if (mounted) setState(() => _toast = '$e');
                  }
                }
              : null,
          child: const Text('TEST SERVER ALERT'),
        ),
      ),
      if (alarms.isEmpty)
        const HudNote('No unacknowledged alarms.')
      else
        for (final a in alarms)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: HudPanel(
              accent: AssimilisBrand.red,
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${a['text'] ?? 'Urgent alarm'}', style: AssimilisBrand.body(14, w: FontWeight.w600)),
                    Text(a['escalated'] == true ? 'Escalated' : 'Waiting for acknowledgement',
                        style: AssimilisBrand.label(10, color: AssimilisBrand.red)),
                  ]),
                ),
                FilledButton(
                  onPressed: () async {
                    await HesAlerts.instance.ack('${a['key']}');
                    await refresh();
                  },
                  child: const Text('ACK'),
                ),
              ]),
            ),
          ),
      const HudHeader('Scheduled reminders'),
      if (reminders.isEmpty)
        const HudNote('No scheduled reminders.')
      else
        for (final r in reminders)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: HudPanel(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${r['text'] ?? ''}', style: AssimilisBrand.body(13)),
                    if (r['at'] is num)
                      Text(
                        DateTime.fromMillisecondsSinceEpoch(((r['at'] as num) * 1000).toInt())
                            .toString()
                            .substring(0, 16),
                        style: AssimilisBrand.label(10),
                      ),
                  ]),
                ),
                IconButton(
                  icon: const Icon(Icons.cancel_outlined, color: AssimilisBrand.muted),
                  onPressed: () async {
                    await _store.cancelReminder('${r['id']}');
                    await refresh();
                  },
                ),
              ]),
            ),
          ),
      const HudHeader('Schedule reminder'),
      HudPanel(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: _remText,
            decoration: const InputDecoration(labelText: 'What should HES remind you to do?'),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: _remDate, decoration: const InputDecoration(labelText: 'YYYY-MM-DD'))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: _remTime, decoration: const InputDecoration(labelText: 'HH:MM'))),
          ]),
          const SizedBox(height: 10),
          FilledButton(
            onPressed: _link.status.value.isConnected
                ? () async {
                    if (_remText.text.trim().isEmpty) return;
                    try {
                      final msg = await _store.scheduleReminder(
                        text: _remText.text.trim(),
                        date: _remDate.text.trim(),
                        time: _remTime.text.trim(),
                      );
                      _remText.clear();
                      if (mounted) setState(() => _toast = msg);
                      await refresh();
                    } catch (e) {
                      if (mounted) setState(() => _toast = '$e');
                    }
                  }
                : null,
            child: const Text('Schedule reminder'),
          ),
        ]),
      ),
    ];
  }

  // ---------------- Modules
  List<Widget> _modulesTab() {
    final list = _modules.isNotEmpty ? _modules : _store.data!.modules.values.toList();
    final active = _store.activeModules.toSet();
    return [
      const HudHeader('Trackers'),
      for (final m in list)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: HudPanel(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            accent: active.contains(m['id']) ? AssimilisBrand.violet : AssimilisBrand.line,
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: active.contains(m['id']),
              title: Text('${m['name'] ?? m['id']}', style: AssimilisBrand.body(14, w: FontWeight.w600)),
              subtitle: Text('${m['domain'] ?? ''} · ${m['kind'] ?? ''}${m['unit'] == null ? '' : ' · ${m['unit']}'}',
                  style: AssimilisBrand.label(10)),
              onChanged: (v) async {
                await _store.setModuleStatus('${m['id']}', v);
                await refresh();
              },
            ),
          ),
        ),
    ];
  }

  // ---------------- Abilities
  List<Widget> _abilitiesTab(HesState s) => [
        HudHeader('Abilities',
            trailing: Text('${s.ap} AP', style: AssimilisBrand.label(12, color: AssimilisBrand.violetSoft))),
        for (final a in _store.abilityDefs) _ability(a, s),
      ];

  Widget _ability(Map<String, dynamic> a, HesState s) {
    final owned = a['unlocked'] == true || s.unlocked.contains(a['id']);
    final ready = !owned && (a['can_unlock'] == true || _store.meets(a['requires'] as Map?, s));
    final col = owned
        ? AssimilisBrand.magenta
        : ready
            ? AssimilisBrand.violet
            : AssimilisBrand.line;
    final cost = ((a['cost_ap'] ?? 1) as num).toInt();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: HudPanel(
        accent: col,
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Icon(owned ? Icons.auto_awesome : Icons.lock_outline_rounded,
              color: owned ? AssimilisBrand.magenta : AssimilisBrand.muted),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${a['name']}', style: AssimilisBrand.body(14, w: FontWeight.w700)),
              Text('${a['desc'] ?? ''}', style: AssimilisBrand.body(12, color: AssimilisBrand.muted)),
              const SizedBox(height: 4),
              Text('${owned ? 'UNLOCKED' : a['requires_text'] ?? ''} · $cost AP', style: AssimilisBrand.label(10)),
            ]),
          ),
          if (!owned)
            FilledButton(
              onPressed: ready && s.ap >= cost
                  ? () async {
                      final r = await _store.unlock(a);
                      setState(() => _toast = r);
                      await refresh();
                    }
                  : null,
              child: const Text('Unlock'),
            ),
        ]),
      ),
    );
  }

  // ---------------- Money / Wealth
  List<Widget> _moneyTab() {
    final entries = (_money?['entries'] as List? ?? const []).cast<Map>();
    final goals = (_money?['goals'] as List? ?? const []).cast<Map>();
    final summary = (_money?['summary'] as Map?) ?? const {};
    return [
      HudHeader('Money · $_moneyMonth'),
      if (!_link.status.value.isConnected)
        const HudNote('Connect to Assimilis V2 to view and log wealth & spending.')
      else ...[
        HudPanel(
          title: 'Monthly summary',
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
            HudStat('In', '${summary['income'] ?? summary['in'] ?? 0}', color: AssimilisBrand.mint),
            HudStat('Out', '${summary['expense'] ?? summary['out'] ?? 0}', color: AssimilisBrand.red),
            HudStat('Net', '${summary['net'] ?? 0}', color: AssimilisBrand.violetSoft),
          ]),
        ),
        const SizedBox(height: 10),
        HudPanel(
          title: 'Log transaction',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              HudChip('expense', selected: _moneyDir == 'expense', onTap: () => setState(() => _moneyDir = 'expense')),
              HudChip('income', selected: _moneyDir == 'income', onTap: () => setState(() => _moneyDir = 'income')),
            ]),
            const SizedBox(height: 8),
            TextField(
              controller: _moneyAmt,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount'),
            ),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: TextField(controller: _moneyMerchant, decoration: const InputDecoration(labelText: 'Merchant')),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(controller: _moneyCategory, decoration: const InputDecoration(labelText: 'Category')),
              ),
            ]),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: () async {
                final amt = double.tryParse(_moneyAmt.text.trim());
                if (amt == null || amt <= 0) return;
                try {
                  final msg = await _store.addMoneyEntry(
                    direction: _moneyDir,
                    amount: amt,
                    merchant: _moneyMerchant.text.trim(),
                    category: _moneyCategory.text.trim(),
                  );
                  _moneyAmt.clear();
                  _moneyMerchant.clear();
                  _moneyCategory.clear();
                  if (mounted) setState(() => _toast = msg);
                  await _loadMoney();
                } catch (e) {
                  if (mounted) setState(() => _toast = '$e');
                }
              },
              child: const Text('Save entry'),
            ),
          ]),
        ),
        if (goals.isNotEmpty) ...[
          const HudHeader('Savings goals'),
          for (final g in goals)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: HudPanel(
                padding: const EdgeInsets.all(10),
                child: Text('${g['name'] ?? 'Goal'} · ${g['saved'] ?? 0} / ${g['target'] ?? 0} ${g['currency'] ?? ''}',
                    style: AssimilisBrand.body(13)),
              ),
            ),
        ],
        const HudHeader('Entries'),
        for (final e in entries.take(40))
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: HudPanel(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${e['merchant'] ?? e['category'] ?? e['direction'] ?? 'Entry'}',
                        style: AssimilisBrand.body(13, w: FontWeight.w600)),
                    Text('${e['direction'] ?? ''} · ${e['amount'] ?? 0} ${e['currency'] ?? ''}',
                        style: AssimilisBrand.label(10)),
                  ]),
                ),
                if (e['id'] != null)
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, color: AssimilisBrand.muted, size: 18),
                    onPressed: () async {
                      await _store.deleteMoneyEntry('${e['id']}');
                      await _loadMoney();
                    },
                  ),
              ]),
            ),
          ),
        if (entries.isEmpty) const HudNote('No entries logged this month.'),
      ],
    ];
  }

  // ---------------- Log
  List<Widget> _logTab() {
    final ev = _events.reversed.take(80).toList();
    return [
      const HudHeader('Log'),
      for (final e in ev)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: HudPanel(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            accent: e['status'] == 'applied' ? AssimilisBrand.violet : AssimilisBrand.line,
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${e['summary'] ?? e['module'] ?? e['kind']}',
                      style: AssimilisBrand.body(13,
                          color: e['status'] == 'applied' ? AssimilisBrand.text : AssimilisBrand.faint)),
                  Text(
                      '${e['at'] is num ? DateTime.fromMillisecondsSinceEpoch(((e['at'] as num) * 1000).toInt()).toString().substring(0, 16) : ''}'
                      ' · ${e['kind'] ?? 'log'}${e['quantity'] == null ? '' : ' · ${e['quantity']}'}${e['status'] == 'applied' ? '' : ' · ${e['status']}'}',
                      style: AssimilisBrand.label(10)),
                ]),
              ),
              if (e['status'] == 'pending')
                IconButton(
                  tooltip: 'Confirm',
                  icon: const Icon(Icons.check_rounded, color: AssimilisBrand.mint, size: 20),
                  onPressed: () async {
                    final msg = await _store.confirmEvent('${e['id']}');
                    setState(() => _toast = msg);
                    await refresh();
                  },
                ),
              if (e['status'] == 'applied')
                IconButton(
                  tooltip: 'Undo',
                  icon: const Icon(Icons.undo_rounded, color: AssimilisBrand.muted, size: 20),
                  onPressed: () async {
                    final msg = await _store.undo('${e['id']}');
                    setState(() => _toast = msg);
                    await refresh();
                  },
                ),
            ]),
          ),
        ),
      if (ev.isEmpty) const HudNote('Nothing logged yet.'),
    ];
  }

  // ---------------- Evolution
  List<Widget> _evolutionTab(HesState s) => [
        HudPanel(
          title: 'Evolution',
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
            HudStat('Level', '${s.level}', color: AssimilisBrand.violetSoft),
            HudStat('Total XP', '${s.xpTotal}'),
            HudStat('Power', s.powerValue.toStringAsFixed(1)),
          ]),
        ),
        const HudHeader('Why did I get this XP?'),
        for (final x in s.xpLog.reversed.take(60))
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              SizedBox(
                width: 64,
                child: Text('${((x['xp'] ?? 0) as num) > 0 ? '+' : ''}${x['xp']} XP',
                    style: AssimilisBrand.label(11,
                        color: ((x['xp'] ?? 0) as num) > 0 ? AssimilisBrand.mint : AssimilisBrand.red)),
              ),
              Expanded(child: Text('${x['why']}', style: AssimilisBrand.body(13))),
              if ('${x['day']}'.length >= 10) Text('${x['day']}'.substring(5, 10), style: AssimilisBrand.label(10)),
            ]),
          ),
        if (s.xpLog.isEmpty) const HudNote('Claim quests and log activities to earn XP.'),
      ];

  // ---------------- Settings
  List<Widget> _settingsTab() {
    final negScoring = _settings['negative_scoring'] == true;
    return [
      const HudHeader('HES Settings'),
      HudPanel(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: _wakeCtrl,
            decoration: const InputDecoration(labelText: 'Wake time (HH:MM)'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Alarm escalation email (optional)'),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Negative scoring', style: AssimilisBrand.body(14)),
            subtitle: Text('Relapses and missed targets can subtract XP', style: AssimilisBrand.label(10)),
            value: negScoring,
            onChanged: (v) async {
              final updated = await _store.saveServerSettings({'negative_scoring': v});
              if (mounted) setState(() => _settings = updated);
            },
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () async {
              final updated = await _store.saveServerSettings({
                'wake_time': _wakeCtrl.text.trim(),
                if (_emailCtrl.text.trim().isNotEmpty) 'alarm_email': _emailCtrl.text.trim(),
              });
              if (mounted) {
                setState(() {
                  _settings = updated;
                  _toast = 'Settings saved.';
                });
              }
            },
            child: const Text('Save settings'),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      HudPanel(
        title: 'Calibration & Connection',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          OutlinedButton.icon(
            onPressed: () => _openOnboarding(reassess: true),
            icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
            label: const Text('Re-run HES Calibration'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: widget.onOpenConnection,
            icon: const Icon(Icons.cloud_sync_rounded, size: 18),
            label: const Text('Manage Assimilis V2 Link'),
          ),
        ]),
      ),
    ];
  }
}
