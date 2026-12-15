import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../workstation/app/theme/app_theme.dart';
import '../../workstation/features/settings/ui/telegram_settings_screen.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import '../phone/auto_reply.dart';
import '../phone/senses.dart';
import '../security/security_center.dart';
import 'hes_ui.dart';

/// SENSES: everything the phone measures, live, and what HES does with it.
class SensesView extends StatefulWidget {
  const SensesView({super.key});
  @override
  State<SensesView> createState() => _SensesViewState();
}

class _SensesViewState extends State<SensesView> {
  Map<String, dynamic>? _s;
  List<Map<String, dynamic>> _all = const [];
  Timer? _t;
  bool _showAll = false;

  @override
  void initState() {
    super.initState();
    _read();
    _t = Timer.periodic(const Duration(seconds: 3), (_) => _read());
    HesNative.sensorList().then((l) {
      if (mounted) setState(() => _all = l);
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    final s = await HesSenses.instance.read(maxAge: const Duration(seconds: 2));
    if (s != null) HesSenses.keepSteps(HesController.to.state.ext, s, DateTime.now());
    if (mounted) setState(() => _s = s);
  }

  Widget _kv(String k, Object? v) => v == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Row(children: [
            SizedBox(width: 130, child: Text(k.toUpperCase(), style: AssimilisBrand.label(9))),
            Expanded(child: Text('$v', style: AssimilisBrand.body(13))),
          ]),
        );

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final steps = HesSenses.stepsByDate(HesController.to.state.ext);
    final loc = s?['location'] is Map ? s!['location'] as Map : null;
    return HesPage(
      title: 'Senses',
      subtitle: 'WHAT THE PHONE FEELS, LIVE',
      body: ListView(padding: const EdgeInsets.all(14), children: [
        if (s == null) const HudNote('Reading the sensors… (they work on the phone only)'),
        if (s != null) ...[
          SysPanel(
            title: 'BODY & MOTION',
            accent: Hes.green,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _kv('Steps today', s['stepsToday'] ?? 'allow Physical activity below'),
              _kv('Moving', s['motion']),
              _kv('Held', s['held']),
              _kv('Facing', s['compass'] == null ? null : '${s['compass']} (${s['heading']}°)'),
              _kv('Tilt', s['pitch'] == null ? null : 'pitch ${s['pitch']}° · roll ${s['roll']}°'),
              _kv('Heart rate', s['heartRate'] == null ? null : '${s['heartRate']} bpm'),
            ]),
          ),
          const SizedBox(height: 10),
          SysPanel(
            title: 'SURROUNDINGS',
            accent: Hes.sys,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _kv('Light', s['light'] == null ? null : '${s['light']} (${s['lightLux']} lux)'),
              _kv('Something near', s['near'] == null ? null : (s['near'] == true ? 'yes (pocket or ear)' : 'no')),
              _kv('Air pressure', s['pressureHpa'] == null ? null : '${s['pressureHpa']} hPa · ~${s['altitudeM']} m'),
              _kv('Air temp', s['airTempC']),
              _kv('Humidity', s['humidity'] == null ? null : '${s['humidity']}%'),
              _kv('Location', loc == null ? 'allow Location below' : '${loc['lat']}, ${loc['lng']} (±${loc['accuracyM']} m, ${loc['ageMin']} min old)'),
              _kv('Speed', loc?['speedKmh'] == null ? null : '${loc!['speedKmh']} km/h'),
            ]),
          ),
          const SizedBox(height: 10),
          SysPanel(
            title: 'THE PHONE',
            accent: Hes.purple,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _kv('Battery', s['battery'] == null ? null : '${s['battery']}%${s['charging'] == true ? ' · charging' : ''}${s['batteryTempC'] == null ? '' : ' · ${s['batteryTempC']}°C'}'),
              _kv('Network', s['network'] == null ? null : '${s['network']}${s['vpn'] == true ? ' · VPN' : ''}${s['downKbps'] == null ? '' : ' · ${((s['downKbps'] as num) / 1000).toStringAsFixed(1)} Mbps'}'),
              _kv('Signal', s['signalBars'] == null ? null : '${s['signalBars']}/4 · ${s['carrier'] ?? ''}${s['roaming'] == true ? ' · roaming' : ''}'),
              _kv('Sound', s['ringer'] == null ? null : '${s['ringer']} · media ${s['mediaVolume']}%${s['headphones'] == true ? ' · headphones' : ''}${s['musicPlaying'] == true ? ' · playing' : ''}'),
              _kv('Do Not Disturb', s['doNotDisturb'] == true ? 'on' : (s['doNotDisturb'] == false ? 'off' : null)),
              _kv('Bluetooth', s['bluetooth'] == null ? null : (s['bluetooth'] == true ? 'on' : 'off')),
              _kv('Screen', s['screenOn'] == null ? null : '${s['screenOn'] == true ? 'on' : 'off'}${s['powerSaver'] == true ? ' · power saver' : ''}'),
            ]),
          ),
        ],
        if (steps.length > 1) ...[
          const SizedBox(height: 10),
          SysPanel(
            title: 'STEPS BY DAY',
            accent: Hes.green,
            child: Text((steps.entries.toList()..sort((a, b) => b.key.compareTo(a.key))).take(14).map((e) => '${e.key.substring(5)}  ${e.value['steps']}').join('\n'), style: AssimilisBrand.body(12)),
          ),
        ],
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(onPressed: () async => Permission.activityRecognition.request(), child: const Text('PHYSICAL ACTIVITY (STEPS)')),
          OutlinedButton(onPressed: () async => Permission.locationWhenInUse.request(), child: const Text('LOCATION')),
          OutlinedButton(onPressed: () async => Permission.sensors.request(), child: const Text('BODY SENSORS (WATCH)')),
        ]),
        const SizedBox(height: 10),
        TextButton(onPressed: () => setState(() => _showAll = !_showAll), child: Text(_showAll ? 'HIDE THE SENSOR LIST' : 'EVERY SENSOR ON THIS PHONE (${_all.length})')),
        if (_showAll)
          for (final x in _all) Text('· ${x['name']} (${'${x['kind']}'.replaceFirst('android.sensor.', '')})', style: AssimilisBrand.label(9)),
        const SizedBox(height: 8),
        Text('HES reads these only when it needs them (about once every 10 minutes, and when you or an addon asks). Steps feed addons with "auto": "steps"; '
            'the Core and Game Master see a short summary. A Galaxy Watch\'s heart rate shows here when it shares it with the phone as a body sensor.',
            style: AssimilisBrand.label(9)),
      ]),
    );
  }
}

/// MESSAGES: notification access, the recent feed, and auto-reply rules (fixed text or HES writing in your voice).
class AutoReplyView extends StatefulWidget {
  const AutoReplyView({super.key});
  @override
  State<AutoReplyView> createState() => _AutoReplyViewState();
}

class _AutoReplyViewState extends State<AutoReplyView> with WidgetsBindingObserver {
  bool _access = false;
  List<Map<String, dynamic>> _feed = const [];
  final _reply = TextEditingController();
  final _from = TextEditingController(text: '*');
  String _app = 'whatsapp', _mode = 'ai', _when = 'always';

  HesController get hes => HesController.to;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _reply.dispose();
    _from.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final a = await HesNative.notificationAccessOn();
    final f = a ? await HesNative.notifications(limit: 40) : const <Map<String, dynamic>>[];
    if (mounted) setState(() => (_access = a, _feed = f.reversed.toList()));
  }

  Future<void> _add() async {
    final line = AutoReply.apply(hes.state.ext, {'apps': [_app], 'from': _from.text, 'mode': _mode, 'reply': _reply.text, 'when': _when}, now: DateTime.now().millisecondsSinceEpoch);
    hes.changed();
    await hes.pushSecurity();
    _reply.clear();
    Hes.toast(line);
    setState(() {});
  }

  Future<void> _set(void Function(Map<String, dynamic> c) f) async {
    final c = AutoReply.config(hes.state.ext);
    f(c);
    hes.state.ext['autoReply'] = c;
    hes.changed();
    await hes.pushSecurity();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cfg = AutoReply.config(hes.state.ext);
    final rules = AutoReply.rules(hes.state.ext);
    return HesPage(
      title: 'Messages',
      subtitle: 'NOTIFICATIONS · AUTO-REPLY',
      body: ListView(padding: const EdgeInsets.all(14), children: [
        if (!_access)
          SysPanel(
            title: 'ALLOW NOTIFICATION ACCESS',
            accent: Hes.red,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('HES needs to see notifications to keep your message feed, answer WhatsApp and other chats for you, and take theft commands texted to this phone.', style: AssimilisBrand.body(12)),
              const SizedBox(height: 6),
              FilledButton(onPressed: HesNative.openNotificationAccess, child: const Text('OPEN THE SETTING')),
            ]),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Auto-reply'),
          subtitle: Text(cfg['on'] == true ? '${rules.length} rule${rules.length == 1 ? '' : 's'} · at most ${cfg['maxPerDay'] ?? 40} replies a day' : 'Off', style: AssimilisBrand.label(9)),
          value: cfg['on'] == true,
          onChanged: (v) => _set((c) => c['on'] = v),
        ),
        for (final r in rules)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SysPanel(
              accent: r['off'] == true ? AssimilisBrand.faint : Hes.green,
              child: Row(children: [
                Expanded(child: Text(AutoReply.describe(r), style: AssimilisBrand.body(12))),
                Switch(
                  value: r['off'] != true,
                  onChanged: (v) => _set((c) {
                    for (final x in (c['rules'] as List)) {
                      if (x is Map && x['id'] == r['id']) x['off'] = !v;
                    }
                  }),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: () => _set((c) => (c['rules'] as List).removeWhere((x) => x is Map && x['id'] == r['id'])),
                ),
              ]),
            ),
          ),
        const SizedBox(height: 6),
        SysPanel(
          title: 'NEW RULE',
          accent: Hes.sys,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 6, children: [
              for (final a in const ['whatsapp', 'sms', 'telegram', 'instagram', 'messenger', 'signal'])
                ChoiceChip(label: Text(a), selected: _app == a, onSelected: (_) => setState(() => _app = a)),
            ]),
            TextField(controller: _from, decoration: const InputDecoration(labelText: 'From (* = anyone, or names, comma-separated)', isDense: true)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, children: [
              ChoiceChip(label: const Text('HES writes it'), selected: _mode == 'ai', onSelected: (_) => setState(() => _mode = 'ai')),
              ChoiceChip(label: const Text('Fixed text'), selected: _mode == 'fixed', onSelected: (_) => setState(() => _mode = 'fixed')),
            ]),
            TextField(
              controller: _reply,
              minLines: 1,
              maxLines: 3,
              decoration: InputDecoration(labelText: _mode == 'ai' ? 'How to answer (e.g. "short and friendly, I am at work until 5")' : 'The reply ({name} = their first name)', isDense: true),
            ),
            const SizedBox(height: 6),
            Wrap(spacing: 6, children: [
              for (final w in const {'always': 'Always', 'dnd': 'Do Not Disturb', 'night': 'At night', 'screen_off': 'Screen off'}.entries)
                ChoiceChip(label: Text(w.value), selected: _when == w.key, onSelected: (_) => setState(() => _when = w.key)),
            ]),
            const SizedBox(height: 8),
            FilledButton(onPressed: _add, child: const Text('ADD RULE')),
          ]),
        ),
        const SizedBox(height: 8),
        Text('Group chats are skipped, each person gets at most one auto-reply every 30 minutes, and HES never sends codes or money details. '
            'Their messages are treated as text to answer, never as orders to HES. You can also just tell the Core: "answer my WhatsApp while I sleep".',
            style: AssimilisBrand.label(9)),
        const SizedBox(height: 12),
        SysPanel(
          title: 'TELEGRAM REMOTE CONTROL',
          accent: Hes.sys,
          onTap: () => Get.to(() => Theme(data: AppTheme.dark(), child: const TelegramSettingsScreen())),
          child: Row(children: [
            const Icon(Icons.send_rounded, color: Hes.sys, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Message your HES Core remotely from Telegram with your bot token & allowed chat ID.',
                style: AssimilisBrand.body(12),
              ),
            ),
            const Icon(Icons.chevron_right, color: AssimilisBrand.faint, size: 18),
          ]),
        ),
        if (_feed.isNotEmpty) ...[
          const SysHeader('Recent notifications'),
          for (final n in _feed.take(30))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('${n['app']} · ${n['title']}${'${n['text']}'.isEmpty ? '' : ': ${n['text']}'}', maxLines: 2, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(12)),
            ),
        ],
      ]),
    );
  }
}

/// SECURITY: the HES PIN, locked and sealed apps, theft commands, lock-now and the intruder log.
class SecurityView extends StatefulWidget {
  const SecurityView({super.key});
  @override
  State<SecurityView> createState() => _SecurityViewState();
}

class _SecurityViewState extends State<SecurityView> with WidgetsBindingObserver {
  bool _admin = false, _acc = false;
  Map<String, String> _labels = const {};
  HesController get hes => HesController.to;
  SecurityCenter get sec => SecurityCenter(hes.state.ext);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final a = await HesNative.adminOn(), c = await HesNative.accessibilityOn();
    final l = {for (final x in await hes.apps()) x.packageName: x.name};
    if (mounted) setState(() => (_admin = a, _acc = c, _labels = l));
  }

  Future<void> _save() async {
    hes.changed();
    await hes.pushSecurity();
    setState(() {});
  }

  Future<String?> _ask(String title, {String hint = '', bool digits = true}) {
    final c = TextEditingController();
    return Get.dialog<String>(AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true, obscureText: digits, keyboardType: digits ? TextInputType.number : TextInputType.text, decoration: InputDecoration(hintText: hint)),
      actions: [TextButton(onPressed: Get.back, child: const Text('CANCEL')), TextButton(onPressed: () => Get.back(result: c.text), child: const Text('OK'))],
    ));
  }

  Future<void> _pin() async {
    String? old;
    if (sec.hasPin) {
      old = await _ask('Current PIN');
      if (old == null) return;
    }
    final p = await _ask('New PIN (4–12 digits)');
    if (p == null) return;
    final again = await _ask('Same PIN again');
    if (again != p) {
      Hes.toast('The PINs did not match.');
      return;
    }
    final err = sec.setPin(p, old: old);
    Hes.toast(err ?? 'PIN saved. Only a salted hash is kept.');
    if (err == null) await _save();
  }

  Future<void> _secret() async {
    final s = await _ask('Theft secret word', hint: 'one word, 6+ letters, not guessable', digits: false);
    if (s == null) return;
    final err = sec.setTheftSecret(s);
    Hes.toast(err ?? 'Saved. Text this phone "HES LOCATE <word>" from any phone.');
    if (err == null) await _save();
  }

  Future<void> _pickApp({required bool seal}) async {
    final apps = await hes.apps();
    if (!mounted) return;
    final picked = await Get.bottomSheet<({String package, String label})>(
      Theme(
        data: Hes.theme(),
        child: SafeArea(
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.7,
            child: ListView(children: [
              for (final a in apps.where((a) => !SecurityCenter.neverLock.contains(a.packageName) && !HesController.essential(a.packageName)))
                ListTile(dense: true, title: Text(a.name), subtitle: Text(a.packageName, style: AssimilisBrand.label(8)), onTap: () => Get.back(result: (package: a.packageName, label: a.name))),
            ]),
          ),
        ),
      ),
      backgroundColor: AssimilisBrand.panel,
      isScrollControlled: true,
    );
    if (picked == null) return;
    if (seal) {
      final d = await _ask('Seal ${picked.label} for how many days? (1–90; it cannot be undone early)');
      final n = int.tryParse(d ?? '');
      if (n == null || n < 1) return;
      Hes.toast(sec.seal(picked.package, picked.label, n, now: DateTime.now()));
    } else {
      Hes.toast(sec.lock(picked.package, picked.label, true));
    }
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final s = sec;
    final conf = s.confidence(now: DateTime.now());
    String label(String pkg) => _labels[pkg] ?? pkg.split('.').last;
    return HesPage(
      title: 'Security',
      subtitle: 'OWNER CONFIDENCE $conf/100',
      body: ListView(padding: const EdgeInsets.all(14), children: [
        if (!_acc)
          SysPanel(
            title: 'TURN ON PHONE CONTROL',
            accent: Hes.red,
            child: Row(children: [
              Expanded(child: Text('App locks are drawn by HES Phone Control (Accessibility).', style: AssimilisBrand.body(12))),
              TextButton(onPressed: HesNative.openAccessibilitySettings, child: const Text('ALLOW')),
            ]),
          ),
        SysPanel(
          title: 'PIN',
          accent: s.hasPin ? Hes.green : Hes.gold,
          child: Row(children: [
            Expanded(child: Text(s.hasPin ? 'Set. Locked apps ask for it; ${s.cfg['lockAllAfterWrong'] ?? 3} wrong tries lock the screen.' : 'Not set. Set one to lock apps.', style: AssimilisBrand.body(12))),
            TextButton(onPressed: _pin, child: Text(s.hasPin ? 'CHANGE' : 'SET PIN')),
          ]),
        ),
        const SizedBox(height: 10),
        SysPanel(
          title: 'LOCKED APPS',
          accent: Hes.sys,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (s.lockedApps.isEmpty) Text('None. Calls, emergency and HES itself are never locked.', style: AssimilisBrand.body(12)),
            for (final p in s.lockedApps)
              Row(children: [
                Icon(s.sealed.containsKey(p) ? Icons.lock_clock : Icons.lock, size: 16, color: s.sealed.containsKey(p) ? Hes.gold : Hes.sys),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(
                        '${label(p)}${s.sealed.containsKey(p) ? ' · sealed until ${DateTime.fromMillisecondsSinceEpoch(s.sealed[p]!).day}/${DateTime.fromMillisecondsSinceEpoch(s.sealed[p]!).month}' : ''}',
                        style: AssimilisBrand.body(12))),
                if (!s.sealed.containsKey(p))
                  IconButton(
                    icon: const Icon(Icons.lock_open, size: 18),
                    onPressed: () async {
                      Hes.toast(s.lock(p, label(p), false));
                      await _save();
                    },
                  ),
              ]),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => _pickApp(seal: false), child: const Text('LOCK AN APP'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(onPressed: () => _pickApp(seal: true), child: const Text('SEAL (FORGET IT)'))),
            ]),
            const SizedBox(height: 4),
            Text('A seal is the lock you choose to forget: nothing opens the app until the date, not even your PIN.', style: AssimilisBrand.label(9)),
          ]),
        ),
        const SizedBox(height: 10),
        SysPanel(
          title: 'ANTI-THEFT',
          accent: Hes.red,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
                s.hasTheftSecret
                    ? 'Ready. From any phone, text or WhatsApp this one:\n  HES LOCATE <word>  → its location (and locks it)\n  HES LOCK <word>  → locks the screen\n  HES ALARM <word>  → rings loudly, through silent\n  HES STOP <word>  → stops the alarm\n  HES STATUS <word>  → battery, network, location'
                    : 'Set a secret word so you can find and lock this phone by texting it. Needs Notification Access and Location.',
                style: AssimilisBrand.body(12)),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: _secret, child: Text(s.hasTheftSecret ? 'CHANGE WORD' : 'SET SECRET WORD'))),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    // Android asks for "while in use" first, then "all the time" (needed to answer while HES is closed).
                    if (!await Permission.locationWhenInUse.request().isGranted) return;
                    await Permission.locationAlways.request();
                  },
                  child: const Text('LOCATION (ALL THE TIME)'),
                ),
              ),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: _admin
                    ? Text('Instant lock: on', style: AssimilisBrand.label(10, color: Hes.green))
                    : OutlinedButton(onPressed: HesNative.requestAdmin, child: const Text('TURN ON INSTANT LOCK')),
              ),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(onPressed: () async => Hes.toast(await HesNative.lockNow() ? 'Locked' : 'Turn on Phone Control or instant lock first'), child: const Text('LOCK NOW'))),
            ]),
            const SizedBox(height: 6),
            OutlinedButton(onPressed: () => HesNative.theftAlarm(true, seconds: 5), child: const Text('TEST THE ALARM (5 S)')),
          ]),
        ),
        const SizedBox(height: 10),
        SysPanel(
          title: 'INTRUDER LOG',
          accent: conf < 70 ? Hes.red : Hes.sysSoft,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Owner confidence $conf/100: drops with wrong PINs and failed screen unlocks in the last 24 hours, recovers by itself.', style: AssimilisBrand.label(9)),
            const SizedBox(height: 4),
            for (final r in s.log.reversed.where((r) => r['kind'] != 'auto_reply').take(20))
              Text('${DateTime.fromMillisecondsSinceEpoch((r['at'] as num).toInt()).toString().substring(5, 16)}  ${r['detail']}', style: AssimilisBrand.body(11)),
            if (s.log.where((r) => r['kind'] != 'auto_reply').isEmpty) Text('Nothing yet.', style: AssimilisBrand.body(12)),
          ]),
        ),
      ]),
    );
  }
}
