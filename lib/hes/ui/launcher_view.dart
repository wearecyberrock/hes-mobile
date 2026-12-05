import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:installed_apps/installed_apps.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../engine/models.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import 'core_view.dart';
import 'guard_view.dart';
import 'hes_ui.dart';

/// Settings for using HES as the phone's home screen.
class LauncherSettingsView extends StatefulWidget {
  const LauncherSettingsView({super.key});
  @override
  State<LauncherSettingsView> createState() => _LauncherSettingsViewState();
}

class _LauncherSettingsViewState extends State<LauncherSettingsView> with WidgetsBindingObserver {
  bool _enabled = false;
  bool _default = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final e = await HesNative.homeModeEnabled();
    final d = await HesNative.isDefaultHome();
    if (mounted) {
      setState(() {
        _enabled = e;
        _default = d;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return HesPage(
      title: 'Home screen',
      body: ListView(padding: const EdgeInsets.all(14), children: [
        Text(
          'HES can replace your home screen: the living Core, today\'s quests and your stats, with every app in the drawer '
          '(search, A–Z, recent, categories). Shielded apps show greyed with their unlock cost. Phone, messages, camera and settings are never locked.',
          style: AssimilisBrand.label(10),
        ),
        const SizedBox(height: 12),
        SysPanel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Offer HES as a home app'),
              value: _enabled,
              onChanged: (v) async {
                await HesNative.setHomeMode(v);
                if (v) await HesNative.openHomePicker();
                _load();
              },
            ),
            Text(_default ? 'HES is your home screen.' : 'Not the default home yet.', style: AssimilisBrand.label(10, color: _default ? Hes.green : AssimilisBrand.muted)),
            const SizedBox(height: 8),
            if (_enabled) FilledButton(onPressed: HesNative.openHomePicker, child: Text(_default ? 'CHANGE HOME APP' : 'SET HES AS HOME')),
            const SizedBox(height: 6),
            OutlinedButton(onPressed: () => Get.to(() => const HomeScreen(preview: true)), child: const Text('PREVIEW')),
          ]),
        ),
        const SizedBox(height: 10),
        Obx(() {
          hes.rev.value;
          return SwitchListTile(
            title: const Text('Classic mode'),
            subtitle: Text('A plain app grid instead of the System view (also in the home screen\'s corner menu)', style: AssimilisBrand.label(9)),
            value: hes.state.settings.launcherClassic,
            onChanged: (v) {
              hes.state.settings.launcherClassic = v;
              hes.changed();
            },
          );
        }),
        const SizedBox(height: 8),
        Text('To leave: tap the corner menu on the home screen → Exit System, or long-press anywhere on it. You can always pick another home app in Settings → Apps → Default apps.',
            style: AssimilisBrand.label(9)),
      ]),
    );
  }
}

/// The HES home screen (launcher). Shown when HES is the phone's home app.
class HomeScreen extends StatefulWidget {
  final bool preview;
  final VoidCallback? onOpenSystem;
  const HomeScreen({super.key, this.preview = false, this.onOpenSystem});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Timer? _clock;
  DateTime _now = DateTime.now();

  HesController get hes => HesController.to;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 20), (_) => setState(() => _now = DateTime.now()));
    hes.apps();
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  void _menu() {
    Get.bottomSheet(
      Theme(
        data: Hes.theme(),
        child: SafeArea(
          child: Obx(() {
            hes.rev.value;
            return Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(leading: const Icon(Icons.dashboard_customize_outlined), title: const Text('Open the System'), onTap: () {
                Get.back();
                _openSystem();
              }),
              SwitchListTile(
                secondary: const Icon(Icons.grid_view),
                title: const Text('Classic mode'),
                value: hes.state.settings.launcherClassic,
                onChanged: (v) {
                  hes.state.settings.launcherClassic = v;
                  hes.changed();
                },
              ),
              ListTile(leading: const Icon(Icons.settings_outlined), title: const Text('Phone settings'), onTap: () {
                Get.back();
                InstalledApps.startApp('com.android.settings');
              }),
              ListTile(
                leading: const Icon(Icons.logout, color: Hes.red),
                title: const Text('Exit System (choose another home app)'),
                onTap: () {
                  Get.back();
                  HesNative.openHomePicker();
                },
              ),
            ]);
          }),
        ),
      ),
      backgroundColor: AssimilisBrand.panel,
    );
  }

  void _openSystem() {
    if (widget.onOpenSystem != null) {
      widget.onOpenSystem!();
    } else {
      Get.back();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Hes.theme(),
      child: PopScope(
        canPop: widget.preview,
        child: Scaffold(
          backgroundColor: Hes.bg,
          body: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onLongPress: _menu,
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) < -300) AppDrawer.open();
            },
            child: Stack(children: [
              const Positioned.fill(child: CustomPaint(painter: SysGrid())),
              SafeArea(
                child: Obx(() {
                  hes.rev.value;
                  return hes.state.settings.launcherClassic ? _classic() : _system();
                }),
              ),
              Positioned(
                top: MediaQuery.of(context).padding.top + 4,
                right: 4,
                child: IconButton(icon: const Icon(Icons.more_vert, color: AssimilisBrand.muted), onPressed: _menu, tooltip: 'Menu'),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _clockBlock() {
    const wd = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 56, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(hm(_now.hour, _now.minute), style: AssimilisBrand.display(46, color: AssimilisBrand.text, w: FontWeight.w500).copyWith(shadows: [const Shadow(color: Hes.sys, blurRadius: 18)])),
        Text('${wd[_now.weekday - 1]} ${_now.day}/${_now.month}', style: AssimilisBrand.label(12, color: Hes.sysSoft)),
      ]),
    );
  }

  Widget _system() {
    final e = hes.e;
    final lv = e.level;
    final open = e.todaysDailies.where((q) => !q.completed).take(3).toList();
    return Column(children: [
      _clockBlock(),
      Expanded(child: CoreView(height: double.infinity, interactive: false, caption: 'HES')),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          RankBadge(e.rank, size: 34),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${hes.state.profile.name.toUpperCase()} · LV ${lv.level}', style: AssimilisBrand.label(11, color: AssimilisBrand.text)),
              const SizedBox(height: 3),
              HudBar(lv.next == 0 ? 0 : lv.xp / lv.next, color: Hes.sys, height: 4),
            ]),
          ),
          const SizedBox(width: 12),
          Text('${hes.state.coins}', style: AssimilisBrand.display(13, color: Hes.gold)),
          const Icon(Icons.toll, size: 14, color: Hes.gold),
          const SizedBox(width: 10),
          Text('${hes.state.streak}', style: AssimilisBrand.display(13, color: Hes.green)),
          const Icon(Icons.local_fire_department, size: 14, color: Hes.green),
        ]),
      ),
      const SizedBox(height: 8),
      if (e.inPenaltyZone)
        Text('PENALTY ZONE ACTIVE', style: AssimilisBrand.label(10, color: Hes.red)),
      for (final q in open)
        InkWell(
          onTap: _openSystem,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            child: Row(children: [
              Icon(Icons.check_box_outline_blank, size: 16, color: Hes.kindColor(q.kind)),
              const SizedBox(width: 8),
              Expanded(child: Text(q.title, style: AssimilisBrand.body(13), overflow: TextOverflow.ellipsis)),
              if (q.target > 1) Text('${q.progress.round()}/${q.target.round()}', style: AssimilisBrand.label(9)),
            ]),
          ),
        ),
      if (open.isEmpty && e.todaysDailies.isNotEmpty)
        Padding(padding: const EdgeInsets.all(6), child: Text('ALL DAILIES CLEARED', style: AssimilisBrand.label(11, color: Hes.green))),
      const SizedBox(height: 10),
      _dock(),
    ]);
  }

  Widget _classic() => Column(children: [
        _clockBlock(),
        const SizedBox(height: 10),
        const Expanded(child: AppGrid(embedded: true)),
        _dock(),
      ]);

  Widget _dock() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          _DockBtn(Icons.call, 'Phone', () => launchUrl(Uri.parse('tel:'))),
          _DockBtn(Icons.sms_outlined, 'Messages', () => launchUrl(Uri.parse('sms:'))),
          _DockBtn(Icons.blur_circular, 'System', _openSystem, color: Hes.sys),
          _DockBtn(Icons.photo_camera_outlined, 'Camera', () async {
            final apps = await hes.apps();
            final cam = apps.where((a) => a.packageName.toLowerCase().contains('camera')).firstOrNull;
            if (cam != null) InstalledApps.startApp(cam.packageName);
          }),
          _DockBtn(Icons.apps, 'Apps', AppDrawer.open),
        ]),
      );
}

class _DockBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;
  const _DockBtn(this.icon, this.label, this.onTap, {this.color = AssimilisBrand.text});
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(30),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AssimilisBrand.panel,
                border: Border.all(color: color == AssimilisBrand.text ? AssimilisBrand.line : color),
                boxShadow: color == AssimilisBrand.text ? null : [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 12)],
              ),
              child: Icon(icon, color: color),
            ),
            const SizedBox(height: 3),
            Text(label.toUpperCase(), style: AssimilisBrand.label(8)),
          ]),
        ),
      );
}

/// Every installed app: search, A–Z, recent / most used, and categories. Shielded apps are greyed with their unlock cost.
class AppDrawer {
  static void open() => Get.to(() => const HesPage(title: 'Apps', body: AppGrid()), transition: Transition.downToUp);
}

class AppGrid extends StatefulWidget {
  final bool embedded;
  const AppGrid({super.key, this.embedded = false});
  @override
  State<AppGrid> createState() => _AppGridState();
}

class _AppGridState extends State<AppGrid> {
  static const _kRecent = 'hes_recent_apps';
  List<AppInfo> _apps = const [];
  Map<String, int> _usage = const {};
  List<String> _recent = const [];
  String _q = '';
  String _tab = 'A–Z';

  HesController get hes => HesController.to;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final apps = await hes.apps();
    final usage = await HesNative.usageToday();
    final recent = (await SharedPreferences.getInstance()).getStringList(_kRecent) ?? const [];
    if (mounted) {
      setState(() {
        _apps = apps;
        _usage = usage;
        _recent = recent;
      });
    }
  }

  static String category(AppInfo a) {
    final s = '${a.packageName} ${a.name}'.toLowerCase();
    bool has(List<String> k) => k.any(s.contains);
    if (HesController.essential(a.packageName)) return 'Essentials';
    if (has(['tiktok', 'musically', 'instagram', 'facebook', 'snapchat', 'twitter', 'x.android', 'reddit', 'discord', 'whatsapp', 'telegram', 'threads', 'messenger', 'pinterest'])) return 'Social';
    if (has(['youtube', 'netflix', 'spotify', 'music', 'video', 'twitch', 'prime', 'disney', 'crunchyroll', 'player', 'podcast'])) return 'Media';
    if (has(['game', 'games', 'supercell', 'roblox', 'mojang', 'epic', 'riot', 'king.', 'playgames'])) return 'Games';
    if (has(['bank', 'pay', 'wallet', 'finance', 'crypto', 'cash', 'money', 'trading', 'invest'])) return 'Money';
    if (has(['fit', 'health', 'workout', 'gym', 'strava', 'sleep', 'meditat', 'calm', 'headspace'])) return 'Health';
    if (has(['docs', 'sheets', 'drive', 'office', 'notion', 'calendar', 'mail', 'gmail', 'outlook', 'keep', 'todo', 'tasks', 'slack', 'zoom', 'teams', 'obsidian'])) return 'Work';
    if (has(['chrome', 'browser', 'firefox', 'maps', 'translate', 'assistant', 'files', 'calculator', 'photos', 'gallery'])) return 'Tools';
    return 'Other';
  }

  Future<void> _launch(AppInfo a, String? lock) async {
    if (lock != null) {
      final rule = hes.state.guardRules.firstWhere((r) => r.packageName == a.packageName);
      final ok = await Get.dialog<bool>(Theme(
        data: Hes.theme(),
        child: AlertDialog(
          title: Text('[ ${a.name.toUpperCase()} // LOCKED ]', style: AssimilisBrand.display(13, color: Hes.red)),
          content: Text('$lock. A 15-minute pass costs ${rule.unlockCost} coins (you have ${hes.state.coins}).', style: AssimilisBrand.body(14)),
          actions: [
            TextButton(onPressed: () => Get.back(result: false), child: const Text('STAY FOCUSED')),
            FilledButton(onPressed: () => Get.back(result: true), child: Text('PASS · ${rule.unlockCost}')),
          ],
        ),
      ));
      if (ok != true) return;
      final err = hes.buyPass(rule);
      if (err != null) {
        Hes.toast(err);
        return;
      }
    }
    final p = await SharedPreferences.getInstance();
    final recent = [a.packageName, ...(p.getStringList(_kRecent) ?? const <String>[]).where((x) => x != a.packageName)].take(12).toList();
    await p.setStringList(_kRecent, recent);
    _recent = recent;
    await InstalledApps.startApp(a.packageName);
  }

  void _options(AppInfo a) {
    final shielded = hes.state.guardRules.any((r) => r.packageName == a.packageName);
    Get.bottomSheet(
      Theme(
        data: Hes.theme(),
        child: SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(title: Text(a.name, style: AssimilisBrand.display(13)), subtitle: Text('${category(a)} · ${_usage[a.packageName] ?? 0} min today', style: AssimilisBrand.label(9))),
            if (!HesController.essential(a.packageName))
              ListTile(
                leading: const Icon(Icons.shield_outlined, color: Hes.red),
                title: Text(shielded ? 'Edit shield' : 'Shield this app'),
                onTap: () async {
                  Get.back();
                  if (!shielded) {
                    hes.state.guardRules.add(GuardRule(id: 'rule-${DateTime.now().millisecondsSinceEpoch}', packageName: a.packageName, label: a.name));
                    hes.e.event('guard', 'Focus Shield on ${a.name}');
                    hes.changed();
                    await hes.pushGuard();
                  }
                  Get.to(() => const GuardView());
                },
              ),
            ListTile(leading: const Icon(Icons.info_outline), title: const Text('App info'), onTap: () {
              Get.back();
              InstalledApps.openSettings(a.packageName);
            }),
          ]),
        ),
      ),
      backgroundColor: AssimilisBrand.panel,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_apps.isEmpty) return const Center(child: CircularProgressIndicator());
    return Obx(() {
      hes.rev.value;
      var list = _apps.where((a) => _q.isEmpty || a.name.toLowerCase().contains(_q)).toList();
      Map<String, List<AppInfo>>? groups;
      if (_q.isEmpty) {
        switch (_tab) {
          case 'Recent':
            final byPkg = {for (final a in _apps) a.packageName: a};
            final rec = _recent.map((p) => byPkg[p]).whereType<AppInfo>().toList();
            final most = (_apps.where((a) => (_usage[a.packageName] ?? 0) > 0).toList()..sort((a, b) => (_usage[b.packageName] ?? 0).compareTo(_usage[a.packageName] ?? 0))).take(12).toList();
            groups = {'Recently opened': rec, 'Most used today': most};
          case 'Categories':
            groups = {};
            for (final a in list) {
              (groups[category(a)] ??= []).add(a);
            }
            groups = Map.fromEntries(groups.entries.toList()..sort((a, b) => a.key == 'Essentials' ? -1 : b.key == 'Essentials' ? 1 : a.key.compareTo(b.key)));
        }
      }
      return Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search apps', isDense: true),
            onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
          ),
        ),
        if (_q.isEmpty)
          SizedBox(
            height: 40,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), children: [
              for (final t in ['A–Z', 'Recent', 'Categories']) HudChip(t, selected: _tab == t, onTap: () => setState(() => _tab = t)),
            ]),
          ),
        Expanded(
          child: groups == null
              ? _grid(list)
              : ListView(children: [
                  for (final g in groups.entries)
                    if (g.value.isNotEmpty) ...[
                      Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 2), child: Text(g.key.toUpperCase(), style: AssimilisBrand.label(10, color: Hes.sysSoft))),
                      _grid(g.value, shrink: true),
                    ],
                ]),
        ),
      ]);
    });
  }

  Widget _grid(List<AppInfo> list, {bool shrink = false}) => GridView.builder(
        shrinkWrap: shrink,
        physics: shrink ? const NeverScrollableScrollPhysics() : null,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, childAspectRatio: 0.82),
        itemCount: list.length,
        itemBuilder: (_, i) {
          final a = list[i];
          final lock = hes.lockReason(a.packageName, _usage[a.packageName] ?? 0);
          final cost = lock == null ? 0 : hes.state.guardRules.firstWhere((r) => r.packageName == a.packageName).unlockCost;
          final icon = a.icon == null ? const Icon(Icons.android, size: 44, color: AssimilisBrand.muted) : Image.memory(a.icon!, width: 46, height: 46, gaplessPlayback: true);
          return InkWell(
            onTap: () => _launch(a, lock),
            onLongPress: () => _options(a),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Stack(clipBehavior: Clip.none, children: [
                lock == null
                    ? icon
                    : Opacity(
                        opacity: 0.35,
                        child: ColorFiltered(colorFilter: const ColorFilter.matrix([0.33, 0.33, 0.33, 0, 0, 0.33, 0.33, 0.33, 0, 0, 0.33, 0.33, 0.33, 0, 0, 0, 0, 0, 1, 0]), child: icon),
                      ),
                if (lock != null) const Positioned(right: -4, bottom: -4, child: Icon(Icons.lock, size: 16, color: Hes.red)),
              ]),
              const SizedBox(height: 5),
              Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: AssimilisBrand.body(11, color: lock == null ? AssimilisBrand.text : AssimilisBrand.faint)),
              if (lock != null) Text('$cost ◈', style: AssimilisBrand.label(8, color: Hes.gold)),
            ]),
          );
        },
      );
}
