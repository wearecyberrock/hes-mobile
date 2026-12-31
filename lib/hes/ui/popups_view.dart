import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../engine/alerts.dart';
import '../engine/nudges.dart';
import '../engine/plan.dart';
import '../engine/triggers.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import 'addon_view.dart';
import 'hes_ui.dart';
import 'self_pages.dart';

/// System → Popups: every reminder and alert HES, the Core and add-ons set. Each shows at its time on top of any app
/// (HES accessibility on) or as a notification, and gets harder to ignore each time it is ignored.
class PopupsView extends StatefulWidget {
  const PopupsView({super.key});

  /// An OPEN button on a popup tied to an add-on.
  static void openAddon(String id) => SelfView.open(AddonView(id: id));

  @override
  State<PopupsView> createState() => _PopupsViewState();
}

class _PopupsViewState extends State<PopupsView> {
  HesController get hes => HesController.to;
  bool _overlay = false;

  // The NEW POPUP form.
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _at = TextEditingController();
  final _every = TextEditingController();
  final _window = TextEditingController();
  final _watch = TextEditingController();
  final _phrase = TextEditingController();
  String _style = 'card';
  bool _hard = false;
  bool _escalate = true;
  bool _voice = false;
  bool _form = false;
  String _wait = '';
  bool _always = false;
  final _who = TextEditingController();

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    for (final c in [_title, _body, _at, _every, _window, _watch, _phrase, _who]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _refresh() async {
    await hes.drainPopups();
    await hes.refreshPopups();
    final o = await HesNative.alertOverlayOn();
    if (mounted) setState(() => _overlay = o);
  }

  Future<void> _create() async {
    final raw = <String, dynamic>{
      'title': _title.text,
      'body': _body.text,
      if (_at.text.trim().isNotEmpty) 'at': _at.text.trim(),
      if (_every.text.trim().isNotEmpty) 'every': _every.text.trim(),
      if (_window.text.trim().isNotEmpty) 'window': _window.text.trim(),
      if (_watch.text.trim().isNotEmpty) 'watch': _watch.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
      if (_wait.isNotEmpty) 'when': {
        'kind': _wait,
        if (Trigger.needsPlace(_wait)) 'place': _who.text.trim(),
        if (_wait == 'message') 'from': _who.text.trim(),
        if (_wait == 'event') 'has': _who.text.trim(),
        if (_window.text.trim().isNotEmpty) 'if': {'between': _window.text.trim()},
      },
      if (_wait.isNotEmpty && _always) 'always': true,
      'style': _style,
      'escalate': _escalate,
      'voice': _voice,
      if (_hard) 'hard': {'wait': 8, 'hold': 2, if (_phrase.text.trim().isNotEmpty) 'type': _phrase.text.trim()},
      'buttons': [
        {'label': 'DONE', 'as': 'done'},
        {'label': '10 MIN', 'as': 'snooze', 'min': 10},
      ],
    };
    final said = await hes.setPopup(raw);
    Hes.toast(said);
    if (said.startsWith('Popup "')) {
      for (final c in [_title, _body, _at, _every, _window, _watch, _phrase, _who]) {
        c.clear();
      }
      setState(() => _form = false);
    }
    await _refresh();
  }

  Widget _field(TextEditingController c, String label, {String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: TextField(controller: c, decoration: InputDecoration(labelText: label, hintText: hint, isDense: true)),
      );

  Widget _newForm() => SysPanel(
        accent: Hes.gold,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _field(_title, 'What it says', hint: 'Drink water'),
          _field(_body, 'More (optional)', hint: 'One full glass'),
          DropdownButtonFormField<String>(
            key: const ValueKey('popup_when'),
            initialValue: _wait,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'When', isDense: true),
            items: [
              const DropdownMenuItem(value: '', child: Text('At a time')),
              for (final k in Trigger.kinds.entries) DropdownMenuItem(value: k.key, child: Text('${k.value[0].toUpperCase()}${k.value.substring(1)}${Trigger.needsPlace(k.key) ? ' …' : ''}')),
            ],
            onChanged: (v) => setState(() => _wait = v ?? ''),
          ),
          const SizedBox(height: 6),
          if (Trigger.needsPlace(_wait)) _field(_who, 'Which place', hint: 'school'),
          if (_wait == 'message') _field(_who, 'From who', hint: 'Mom'),
          if (_wait == 'event') _field(_who, 'With this word in it (optional)', hint: 'exam'),
          if (_wait.isNotEmpty)
            SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text('Every time, not only once', style: AssimilisBrand.label(10)), value: _always, onChanged: (v) => setState(() => _always = v)),
          if (_wait.isEmpty) Row(children: [
            Expanded(child: _field(_at, 'Time', hint: '14:00 (empty = now)')),
            const SizedBox(width: 8),
            Expanded(child: _field(_every, 'Repeat every', hint: '120 or 2h')),
          ]),
          _field(_window, 'Only between', hint: '08:00-22:00'),
          _field(_watch, 'Watch apps (opening one while not done = doing it wrong)', hint: 'tiktok, instagram'),
          Wrap(spacing: 6, children: [
            for (final s in AlertSpec.styles)
              ChoiceChip(label: Text(s.toUpperCase()), selected: _style == s, onSelected: (_) => setState(() => _style = s)),
          ]),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text('Gets harder when ignored', style: AssimilisBrand.label(10)),
            value: _escalate,
            onChanged: (v) => setState(() => _escalate = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text('Hard to dismiss (wait 8 s, hold the button)', style: AssimilisBrand.label(10)),
            value: _hard,
            onChanged: (v) => setState(() => _hard = v),
          ),
          if (_hard) _field(_phrase, 'Phrase to type before DONE (optional)', hint: 'I drank water'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text('Say it out loud', style: AssimilisBrand.label(10)),
            value: _voice,
            onChanged: (v) => setState(() => _voice = v),
          ),
          FilledButton(onPressed: _create, child: const Text('SET POPUP')),
        ]),
      );

  Widget _card(Map<String, dynamic> p) {
    final st = AlertSpec.stateOf(p);
    final level = (st['level'] as num?)?.toInt() ?? 0;
    final ended = st['ended'] == true;
    final id = '${p['id']}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SysPanel(
        accent: ended ? AssimilisBrand.faint : (level >= 2 ? Hes.red : (level == 1 ? Hes.gold : Hes.sys)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('${p['title']}', style: AssimilisBrand.body(14, w: FontWeight.w600))),
            Text('LVL $level', style: AssimilisBrand.label(9, color: level >= 2 ? Hes.red : Hes.sysSoft)),
          ]),
          if ('${p['body'] ?? ''}'.isNotEmpty) Text('${p['body']}', style: AssimilisBrand.label(10, color: Hes.sysSoft)),
          const SizedBox(height: 4),
          Text(AlertSpec.line(p).replaceFirst('$id: ', ''), style: AssimilisBrand.label(9)),
          Wrap(spacing: 8, children: [
            TextButton(
              onPressed: () async {
                await HesNative.alertShowNow(id, why: 'Test');
                Hes.toast(_overlay ? 'Shown.' : 'Sent as a notification (turn on HES accessibility for the popup over apps).');
                await Future<void>.delayed(const Duration(milliseconds: 400));
                await _refresh();
              },
              child: const Text('TEST'),
            ),
            if (level > 0)
              TextButton(
                onPressed: () async {
                  await HesNative.alertReset(id);
                  await _refresh();
                },
                child: const Text('RESET LEVEL'),
              ),
            if (p['addon'] != null) TextButton(onPressed: () => PopupsView.openAddon('${p['addon']}'), child: const Text('OPEN ADD-ON')),
            TextButton(
              onPressed: () async {
                Hes.toast(await hes.cancelPopup(id));
                await _refresh();
              },
              child: Text('REMOVE', style: AssimilisBrand.label(10, color: Hes.red)),
            ),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return HesPage(
      title: 'Popups',
      subtitle: 'REMINDERS · ALERTS · HARDER WHEN IGNORED',
      actions: [IconButton(tooltip: 'New popup', icon: Icon(_form ? Icons.close : Icons.add), onPressed: () => setState(() => _form = !_form))],
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: Obx(() {
          hes.popupsRev.value;
          final list = hes.popups;
          final log = ((hes.state.ext['alertLog'] as List?) ?? const []).whereType<Map>().where((m) => m['kind'] != 'shown').toList();
          return ListView(padding: const EdgeInsets.all(14), children: [
            Text(
                'Popups come at their time on top of any app, even with HES closed. Ignore one and it comes back sooner, '
                'bigger (banner → card → full screen), with a wait before its buttons work, vibration and voice. DONE resets it. '
                'Ask the Core ("remind me to drink water every 2 hours, make it hard to ignore") or an add-on can set them.',
                style: AssimilisBrand.label(9)),
            if (!_overlay)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SysPanel(
                  accent: Hes.gold,
                  child: Row(children: [
                    Expanded(child: Text('HES accessibility is off: popups come as notifications. Turn it on to draw them over apps.', style: AssimilisBrand.label(10, color: Hes.gold))),
                    TextButton(onPressed: HesNative.openAccessibilitySettings, child: const Text('TURN ON')),
                  ]),
                ),
              ),
            const SizedBox(height: 10),
            if (_form) _newForm(),
            SysHeader('Popups (${list.length})'),
            if (list.isEmpty) Text('None yet. Tap + or ask the Core.', style: AssimilisBrand.label(10)),
            for (final p in list) _card(p),
            const SysHeader('What I say by myself'),
            _ownPopups(),
            if (log.isNotEmpty) ...[
              const SysHeader('Lately'),
              for (final m in log.reversed.take(20))
                Text('${_hm((m['at'] as num?)?.toInt() ?? 0)}  ${AlertSpec.eventLine(m)}', style: AssimilisBrand.label(9)),
            ],
          ]);
        }),
      ),
    );
  }

  static const _kinds = {
    'slip': 'You are slipping', 'weak_hour': 'A weak hour is coming', 'evening': 'Evening talk', 'budget': 'Budgets', 'payment': 'Payments that look wrong', //
    'leave': 'Time to leave', 'place': 'Name this place', 'birthday': 'Birthdays', 'promise': 'Promises', 'quiet': 'People you have not talked to', //
    'check_back': 'Was it right?', 'letter': 'Letters from past you', 'write_letter': 'Write to future you', 'agent_note': 'Notes from other agents', //
    'mission': 'Missions that need you', 'watcher': 'Things I watch', 'addon': 'Add-ons that need your yes', 'terminal': 'Terminal jobs', 'buds': 'Talking in your earbuds', 'client': 'Clients who wait',
  };

  /// Quiet hours, how often, and which kinds: the one place for everything HES starts by itself.
  Widget _ownPopups() {
    final n = Nudges(hes.state.ext);
    void set(void Function() f) {
      f();
      hes.changed();
      setState(() {});
    }

    Future<void> pick(bool from) async {
      final m = from ? n.from : n.to, t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60));
      if (t == null) return;
      set(() => from ? n.setQuiet(t.hour * 60 + t.minute, n.to) : n.setQuiet(n.from, t.hour * 60 + t.minute));
    }

    Widget step(String label, int v, int by, void Function(int) to) => Row(children: [
          Expanded(child: Text(label, style: AssimilisBrand.label(10))),
          IconButton(tooltip: 'Less', visualDensity: VisualDensity.compact, icon: const Icon(Icons.remove, size: 18), onPressed: () => set(() => to(v - by))),
          Text('$v', style: AssimilisBrand.body(13)),
          IconButton(tooltip: 'More', visualDensity: VisualDensity.compact, icon: const Icon(Icons.add, size: 18), onPressed: () => set(() => to(v + by))),
        ]);
    return SysPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Your own reminders and alarms always come. This is for what I bring up myself. Today: ${n.todayCount(DateTime.now())} of ${n.perDay}.', style: AssimilisBrand.label(10)),
        SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text('Quiet hours', style: AssimilisBrand.label(11)), value: n.quietOn, onChanged: (v) => set(() => n.quietOn = v)),
        if (n.quietOn)
          Wrap(spacing: 8, children: [
            OutlinedButton(onPressed: () => pick(true), child: Text('FROM ${Plan.hm(n.from)}')),
            OutlinedButton(onPressed: () => pick(false), child: Text('TO ${Plan.hm(n.to)}')),
          ]),
        step('At most a day', n.perDay, 1, (v) => n.perDay = v),
        step('Minutes between two', n.gapMin, 15, (v) => n.gapMin = v),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('Which kinds${n.muted.isEmpty ? '' : ' (${n.muted.length} off)'}', style: AssimilisBrand.label(11)),
          children: [
            for (final k in _kinds.entries)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(k.value, style: AssimilisBrand.label(10)),
                subtitle: n.closedInARow(k.key) >= 3 ? Text('You closed the last ${n.closedInARow(k.key)}, so I ask less often', style: AssimilisBrand.label(9, color: Hes.gold)) : null,
                value: !n.muted.contains(k.key),
                onChanged: (v) => set(() => n.mute(k.key, !v)),
              ),
          ],
        ),
      ]),
    );
  }

  static String _hm(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }
}

/// HES's own popup page, for when the popup cannot be drawn over apps (accessibility off): opened from the
/// notification. Same rules: the wait, holding, the phrase. Back does not close it; only its buttons do.
class PopupPage extends StatefulWidget {
  final Map<String, dynamic> spec;
  const PopupPage({super.key, required this.spec});

  static bool _open = false;

  static void show(String raw) {
    if (_open) return;
    try {
      final spec = (jsonDecode(raw) as Map).cast<String, dynamic>();
      _open = true;
      Get.to<void>(() => PopupPage(spec: spec), fullscreenDialog: true, routeName: '/PopupPage')?.whenComplete(() => _open = false);
    } catch (_) {
      _open = false;
    }
  }

  @override
  State<PopupPage> createState() => _PopupPageState();
}

class _PopupPageState extends State<PopupPage> {
  Map<String, dynamic> get s => widget.spec;
  late int _left;
  Timer? _tick;
  final _typed = TextEditingController();
  String? _holding;
  DateTime? _down;

  int get _level => (AlertSpec.stateOf(s)['level'] as num?)?.toInt() ?? 0;
  bool get _esc => (s['escalate'] as Map?)?['on'] != false;
  int get _hold => ((s['hard'] as Map?)?['hold'] as num?)?.toInt() ?? 0;
  String get _phrase => '${(s['hard'] as Map?)?['type'] ?? ''}';

  @override
  void initState() {
    super.initState();
    final wait = ((s['hard'] as Map?)?['wait'] as num?)?.toInt() ?? 0;
    _left = (_esc ? wait + 5 * _level : wait).clamp(0, 120);
    if (_left > 0) {
      _tick = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) return;
        setState(() => _left--);
        if (_left <= 0) t.cancel();
      });
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _typed.dispose();
    super.dispose();
  }

  Color get _accent {
    final c = '${s['color'] ?? ''}'.replaceFirst('#', '');
    final v = int.tryParse(c.length == 6 ? 'FF$c' : c, radix: 16);
    return v == null ? Hes.sys : Color(v);
  }

  bool _ready(Map b) {
    if (_left > 0) return false;
    if (_phrase.isEmpty || b['as'] != 'done') return true;
    return _typed.text.trim().toLowerCase() == _phrase.trim().toLowerCase();
  }

  Future<void> _press(Map b) async {
    final kind = '${b['as'] ?? 'done'}';
    // OPEN is done + this page opens the add-on itself (Android would start HES again).
    await HesNative.alertRespond('${s['id']}', button: '${b['id']}', as: kind == 'open' ? 'done' : kind, min: (b['min'] as num?)?.toInt() ?? 10);
    if (!mounted) return;
    Get.back<void>();
    if (kind == 'open' && s['addon'] != null) PopupsView.openAddon('${s['addon']}');
    unawaited(HesController.to.drainPopups());
  }

  @override
  Widget build(BuildContext context) {
    final buttons = ((s['buttons'] as List?) ?? const [{'id': 'done', 'label': 'DONE', 'as': 'done'}]).whereType<Map>().toList();
    final ignored = (AlertSpec.stateOf(s)['ignored'] as num?)?.toInt() ?? 0;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Color.lerp(Hes.bg, _accent, 0.12),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('[ ${s['tag'] ?? 'REMINDER'}${_level > 0 ? ' · LVL $_level' : ''}${ignored > 0 ? ' · IGNORED $ignored×' : ''} ]',
                  style: AssimilisBrand.label(11, color: _accent)),
              const SizedBox(height: 10),
              Text('${s['title']}', style: AssimilisBrand.display(24, color: Colors.white)),
              if ('${s['body'] ?? ''}'.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('${s['body']}', style: AssimilisBrand.body(16, color: Hes.sysSoft)),
              ],
              if ('${AlertSpec.stateOf(s)['reason'] ?? ''}'.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('⚠ ${AlertSpec.stateOf(s)['reason']}', style: AssimilisBrand.label(11, color: Hes.gold)),
              ],
              if (_phrase.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Type: "$_phrase"', style: AssimilisBrand.label(11, color: _accent)),
                TextField(controller: _typed, onChanged: (_) => setState(() {})),
              ],
              const SizedBox(height: 20),
              if (_left > 0) Text('Buttons work in ${_left}s', style: AssimilisBrand.label(10)),
              for (final b in buttons.take(3))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _hold > 0
                      ? Listener(
                          onPointerDown: (_) {
                            if (!_ready(b)) return;
                            setState(() {
                              _holding = '${b['id']}';
                              _down = DateTime.now();
                            });
                          },
                          onPointerUp: (_) {
                            final held = _ready(b) && _holding == '${b['id']}' && _down != null && DateTime.now().difference(_down!).inMilliseconds >= _hold * 1000;
                            setState(() => _holding = null);
                            if (held) _press(b);
                          },
                          onPointerCancel: (_) => setState(() => _holding = null),
                          child: OutlinedButton(
                            onPressed: _ready(b) ? () {} : null,
                            child: Text(_holding == '${b['id']}' ? '${b['label']} …' : '${b['label']} (HOLD ${_hold}s)'),
                          ),
                        )
                      : OutlinedButton(onPressed: _ready(b) ? () => _press(b) : null, child: Text('${b['label']}')),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
