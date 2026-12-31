import 'dart:async';
import 'dart:convert';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../engine/addon_builder.dart';
import '../engine/addon_live.dart';
import '../engine/addon_perms.dart';
import '../engine/addons.dart';
import '../engine/engine.dart';
import '../engine/models.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import '../phone/senses.dart';
import '../tools/self_debugger.dart';
import '../voice/hes_voice.dart';
import '../engine/upgrades.dart';
import 'addon_browser.dart';
import 'upgrades_view.dart';
import 'cards.dart';
import 'hes_ui.dart';

/// Every addon the AI built, and the ones it suggests. Each one is data (fields, goal, views, automations, maybe
/// a screen); this page draws them from templates.
class AddonsView extends StatelessWidget {
  const AddonsView({super.key});

  static String describeDesign(Map d) {
    final fs = ((d['fields'] as List?) ?? const []).whereType<Map>().toList();
    final auto = fs.where((f) => f['auto'] != null).map((f) => '${f['label']}').toList();
    final g = d['goal'] is Map ? d['goal'] as Map : null;
    final rules = ((d['rules'] as List?) ?? const []).length;
    return [
      if (fs.any((f) => f['auto'] == null)) 'Records ${fs.where((f) => f['auto'] == null).map((f) => '${f['label']}').join(', ')}',
      if (auto.isNotEmpty) '${fs.any((f) => f['auto'] == null) ? 'the phone fills' : 'The phone fills'} ${auto.join(', ')}',
      if (g != null) '${g['op'] == 'max' ? 'limit' : 'goal'} ${Addons.fmt(g['value'])} a ${g['per']}',
      if (rules > 0) '$rules automation${rules == 1 ? '' : 's'}',
      if ('${d['html'] ?? ''}'.isNotEmpty) 'its own screen',
    ].join(' · ');
  }

  /// "What should I build?": goes to the Core with the app-builder skill, so it designs the brief properly.
  static Future<void> buildDialog() async {
    final c = TextEditingController();
    final t = await Get.dialog<String>(AlertDialog(
      title: const Text('Build anything'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(controller: c, autofocus: true, minLines: 2, maxLines: 5, decoration: const InputDecoration(hintText: 'Chess against the computer · blackjack · a maths helper that teaches fractions step by step · a Pomodoro timer · a quiz on my biology notes…')),
        const SizedBox(height: 6),
        Text('The more you say, the better it gets. You can change it later.', style: AssimilisBrand.label(9)),
      ]),
      actions: [TextButton(onPressed: Get.back, child: const Text('CANCEL')), FilledButton(onPressed: () => Get.back(result: c.text), child: const Text('BUILD'))],
    ));
    if (t == null || t.trim().isEmpty) return;
    Hes.toast('The Core is designing it. Watch for the EVOLUTION notice.');
    await HesController.to.send(t.trim(), skill: 'build_app', shown: '/build ${t.trim()}');
  }

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return HesPage(
      title: 'Addons',
      subtitle: 'THE SYSTEM BUILDS WHAT YOU NEED',
      body: Obx(() {
        hes.rev.value;
        final list = hes.state.addons;
        final x = Addons(hes.e);
        final sugs = x.pending;
        return ListView(padding: const EdgeInsets.all(14), children: [
          if (list.isEmpty && sugs.isEmpty)
            const HudNote('No addons yet. HES builds whatever you ask for: "make me chess", "a card game", "teach me algebra the easy way", '
                '"track my sugar", "a study planner with a 25-minute timer". It writes the whole app, keeps every version, and changes '
                'it when you ask. Or let it look at your phone data and suggest some.'),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: FilledButton.icon(
              icon: const Icon(Icons.construction, size: 18),
              onPressed: () => buildDialog(),
              label: const Text('BUILD ANYTHING: AN APP, A GAME, A TUTOR'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.auto_awesome, size: 18),
                  onPressed: hes.suggesting.value ? null : () async => Hes.toast(await hes.suggestAddons()),
                  label: Text(hes.suggesting.value ? 'THINKING…' : 'SUGGEST'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.content_paste, size: 18),
                  onPressed: () async {
                    final clip = (await Clipboard.getData('text/plain'))?.text ?? '';
                    if (!clip.contains('hesAddon')) {
                      Hes.toast('Copy a shared HES addon (SHARE DESIGN on someone\'s addon) first.');
                      return;
                    }
                    Hes.toast(hes.importAddon(clip));
                  },
                  label: const Text('PASTE ADDON'),
                ),
              ),
            ]),
          ),
          for (final b in hes.building.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SysPanel(
                title: b.key,
                accent: Hes.gold,
                child: Row(children: [
                  const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 10),
                  Expanded(child: Text('BUILDING · ${b.value}', style: AssimilisBrand.label(10, color: Hes.gold))),
                ]),
              ),
            ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Install without asking'),
            subtitle: Text(hes.state.settings.addonAutoInstall ? 'The System installs the addons it designs and tells you' : 'The System suggests; you tap INSTALL', style: AssimilisBrand.label(9)),
            value: hes.state.settings.addonAutoInstall,
            onChanged: (v) {
              hes.state.settings.addonAutoInstall = v;
              hes.changed();
            },
          ),
          if (sugs.isNotEmpty) ...[
            const SysHeader('Suggested for you'),
            for (final g in sugs)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SysPanel(
                  title: '${(g['design'] as Map)['name']}${g['evolves'] == null ? '' : ' (upgrade)'}',
                  accent: Hes.gold,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if ('${g['why'] ?? ''}'.isNotEmpty) Text('${g['why']}', style: AssimilisBrand.body(12)),
                    const SizedBox(height: 4),
                    Text(describeDesign(g['design'] as Map), style: AssimilisBrand.label(9)),
                    Text('from ${g['from'] ?? 'the System'}', style: AssimilisBrand.label(8, color: AssimilisBrand.faint)),
                    const SizedBox(height: 6),
                    Row(children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: () {
                            try {
                              Hes.toast(hes.installSuggestion('${g['id']}'));
                            } catch (err) {
                              Hes.toast('$err'.replaceFirst('Bad state: ', ''));
                            }
                          },
                          child: const Text('INSTALL'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: OutlinedButton(onPressed: () => hes.declineSuggestion('${g['id']}'), child: const Text('NO THANKS'))),
                    ]),
                  ]),
                ),
              ),
          ],
          if (list.isNotEmpty) const SysHeader('Installed'),
          for (final a in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SysPanel(
                title: '${a['name']}',
                accent: HesCard.accentOf('${a['accent']}'),
                onTap: () => Get.to(() => AddonView(id: '${a['id']}')),
                trailing: const Icon(Icons.chevron_right, size: 18, color: AssimilisBrand.faint),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if ('${a['description'] ?? ''}'.isNotEmpty)
                    Text('${a['description']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: AssimilisBrand.label(10)),
                  if (x.goalStatus(a) case final g?)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(g.line, style: AssimilisBrand.body(12, color: g.ok ? Hes.green : Hes.red)),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Builder(builder: (_) {
                      final entryCount = ((a['entries'] as List?) ?? const []).length;
                      final ruleCount = ((a['rules'] as List?) ?? const []).length;
                      return Text(
                        '${Addons.brokenWith(a) != null ? 'NEEDS A FIX · ' : ''}${a['kind'] == 'app' ? 'app · ' : ''}'
                        '$entryCount ${entryCount == 1 ? 'entry' : 'entries'} · v${a['version'] ?? 1}'
                        '${x.streak(a) > 0 ? ' · streak ${x.streak(a)}d' : ''}'
                        '${'${a['html'] ?? ''}'.isNotEmpty ? ' · custom screen' : ''}'
                        '${((a['fields'] as List?) ?? const []).any((f) => f is Map && f['auto'] != null) ? ' · auto' : ''}'
                        '${ruleCount > 0 ? ' · $ruleCount automation${ruleCount == 1 ? '' : 's'}' : ''}',
                        style: AssimilisBrand.label(9, color: AssimilisBrand.faint),
                      );
                    }),
                  ),
                ]),
              ),
            ),
        ]);
      }),
    );
  }
}

/// The template views of an addon as one panel card (shared with chat cards, so it looks the same everywhere).
Map<String, dynamic> addonPanel(HesEngine e, Map<String, dynamic> a) {
  final x = Addons(e);
  final fs = ((a['fields'] as List?) ?? const []).whereType<Map>().toList();
  final main = fs.where((f) => const {'number', 'count', 'duration', 'rating', 'check'}.contains(f['kind'])).firstOrNull;
  final g = x.goalStatus(a);
  final sections = <Map<String, dynamic>>[];
  String unit(Object? key) => '${fs.where((f) => f['key'] == key).firstOrNull?['unit'] ?? ''}';
  for (final v in ((a['views'] as List?) ?? const []).whereType<Map>()) {
    switch (v['kind']) {
      case 'today':
        if (main == null) break;
        final k = '${g == null ? main['key'] : (a['goal'] as Map)['field']}';
        final today = x.dayTotal(a, k, e.today);
        sections.add({
          'kind': 'metrics',
          'items': [
            {'label': 'Today', 'value': '${Addons.fmt(today)}${unit(k).isEmpty ? '' : ' ${unit(k)}'}', if (g != null) 'delta': '${(a['goal'] as Map)['op'] == 'max' ? 'max' : 'goal'} ${Addons.fmt(g.target)}${unit(k).isEmpty ? '' : ' ${unit(k)}'}${g.ok ? '' : ((a['goal'] as Map)['op'] == 'max' ? ' · over' : '')}', 'tone': g == null ? 'neutral' : (g.ok ? 'good' : 'bad')},
            {'label': '7-day avg', 'value': Addons.fmt(((x.series(a, k).fold(0.0, (t, d) => t + d.value) / 7) * 10).round() / 10), 'tone': 'neutral'},
            if (a['goal'] is Map && (a['goal'] as Map)['per'] != 'week') {'label': 'Streak', 'value': '${x.streak(a)}d', 'tone': x.streak(a) > 0 ? 'good' : 'neutral'},
          ],
        });
      case 'streak':
        if (!(sections.any((s) => s['kind'] == 'metrics'))) sections.add({'kind': 'metrics', 'items': [{'label': 'Streak', 'value': '${x.streak(a)}d', 'tone': 'good'}]});
      case 'bars':
        final k = '${v['field'] ?? main?['key'] ?? ''}';
        if (k.isEmpty) break;
        final days = (v['days'] as num?)?.toInt() ?? 7;
        final goal = a['goal'] is Map && (a['goal'] as Map)['field'] == k && (a['goal'] as Map)['per'] == 'day' ? a['goal'] as Map : null;
        final s = x.series(a, k, days: days);
        sections.add({
          'kind': 'bars',
          'title': '${v['title'] ?? 'Last $days days'}${unit(k).isEmpty ? '' : ' (${unit(k)})'}',
          if (goal != null) 'max': [goal['value'] as num, ...s.map((d) => d.value)].reduce((p, q) => p > q ? p : q),
          'items': [
            for (final d in s.skip(s.length > 10 ? s.length - 10 : 0))
              {
                'label': () {
                  final t = DateTime.parse(d.day);
                  return days <= 7 ? const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][t.weekday - 1] : '${t.month}/${t.day}';
                }(),
                'value': d.value,
                'text': Addons.fmt(d.value),
                if (goal != null) 'tone': (goal['op'] == 'max' ? d.value <= (goal['value'] as num) : d.value >= (goal['value'] as num)) ? 'good' : 'bad',
              },
          ],
        });
      case 'list':
        final en = ((a['entries'] as List?) ?? const []).whereType<Map>().toList().reversed.take(8).toList();
        if (en.isEmpty || fs.isEmpty) break;
        sections.add({
          'kind': 'table',
          'title': 'Recent',
          'columns': ['when', for (final f in fs.take(3)) '${f['label']}'],
          'rows': [
            for (final r in en)
              [
                () {
                  final t = DateTime.fromMillisecondsSinceEpoch((r['at'] as num).toInt());
                  return '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
                }(),
                for (final f in fs.take(3)) (r['v'] as Map?)?[f['key']] == null ? '—' : Addons.fmt((r['v'] as Map)[f['key']]),
              ],
          ],
        });
    }
  }
  return {'template': 'panel', 'title': '${a['name']}', 'subtitle': '${a['description'] ?? ''}', 'accent': '${a['accent'] ?? 'purple'}', 'sections': sections};
}

class AddonView extends StatefulWidget {
  final String id;
  const AddonView({super.key, required this.id});
  @override
  State<AddonView> createState() => _AddonViewState();
}

class _AddonViewState extends State<AddonView> {
  final _vals = <String, dynamic>{};
  final _text = <String, TextEditingController>{};
  final _note = TextEditingController();
  final _evolve = TextEditingController();

  HesController get hes => HesController.to;
  Map<String, dynamic>? get _a => hes.state.addons.where((a) => a['id'] == widget.id).firstOrNull;

  @override
  void initState() {
    super.initState();
    final a = _a;
    if (a != null) {
      hes.addonOpened(a);
      final sc = a['screen'];
      if (sc is Map && sc['fullscreen'] == true && ('${a['html'] ?? ''}'.isNotEmpty || a['kind'] == 'browser')) {
        WidgetsBinding.instance.addPostFrameCallback((_) => Get.to(() => AddonPlay(id: widget.id)));
      }
    }
  }

  Future<void> _export(Map<String, dynamic> a, String how) async {
    final name = Addons.slug('${a['name']}');
    switch (how) {
      case 'csv' || 'json':
        final dir = await getTemporaryDirectory();
        final f = File('${dir.path}/$name.${how == 'csv' ? 'csv' : 'json'}');
        await f.writeAsString(how == 'csv' ? Addons.exportCsv(a) : const JsonEncoder.withIndent(' ').convert(Addons.exportData(a)));
        await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], text: '${a['name']} data from HES'));
      case 'copy':
        await Clipboard.setData(ClipboardData(text: jsonEncode(Addons.exportData(a))));
        Hes.toast('Data copied');
      case 'design':
        final j = jsonEncode(Addons.shareable(a));
        await Clipboard.setData(ClipboardData(text: j));
        await SharePlus.instance.share(ShareParams(text: j, subject: '${a['name']} (HES addon)'));
    }
  }

  /// Asks Claude Code / Codex (Termux) for a better version; it comes back as a proposal to approve.
  Future<void> _askUpgrade(Map<String, dynamic> a, String cli) async {
    final goal = TextEditingController();
    final go = await Get.dialog<bool>(AlertDialog(
      title: Text('Ask ${cli == 'codex' ? 'Codex' : 'Claude Code'}'),
      content: TextField(controller: goal, maxLines: 3, decoration: const InputDecoration(hintText: 'What should be better? (empty = its own best ideas)')),
      actions: [
        TextButton(onPressed: () => Get.back(result: false), child: const Text('CANCEL')),
        FilledButton(onPressed: () => Get.back(result: true), child: const Text('ASK')),
      ],
    ));
    if (go == true) Hes.toast(await hes.startUpgrade('${a['name']}', agent: cli, goal: goal.text));
    goal.dispose();
  }

  void _versions(Map<String, dynamic> a) {
    final h = ((a['history'] as List?) ?? const []).whereType<Map>().toList();
    Get.bottomSheet(
      Theme(
        data: Hes.theme(),
        child: SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
                padding: const EdgeInsets.all(14),
                child: Text('[ VERSIONS ] now v${a['version'] ?? 1}${a['builtBy'] == null ? '' : ' · built by ${a['builtBy']}'}', style: AssimilisBrand.label(12, color: Hes.sysSoft))),
            if (h.isEmpty) const Padding(padding: EdgeInsets.fromLTRB(14, 0, 14, 20), child: Text('No older versions yet. Every change keeps the one before.')),
            for (var i = 0; i < h.length; i++)
              ListTile(
                dense: true,
                title: Text('v${h[i]['v']}${h[i]['by'] == null ? '' : ' · built by ${h[i]['by']}'} · ${_AddonViewState._date((h[i]['at'] as num?)?.toInt() ?? 0)}'),
                subtitle: Text('${h[i]['note'] ?? ''}${'${h[i]['note'] ?? ''}'.isEmpty ? '' : ' · '}${(('${h[i]['html']}').length / 1024).ceil()} KB', maxLines: 2),
                trailing: TextButton(
                  onPressed: () {
                    Get.back();
                    Hes.toast(hes.rollbackAddon(a, i));
                  },
                  child: const Text('GO BACK'),
                ),
              ),
          ]),
        ),
      ),
      backgroundColor: AssimilisBrand.panel,
    );
  }

  void _fetchLog(Map<String, dynamic> a) {
    final l = AddonGate(() => hes.state.ext).entries(addon: a, limit: 150);
    Get.bottomSheet(
      Theme(
        data: Hes.theme(),
        child: SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(padding: const EdgeInsets.all(14), child: Text('[ WHAT ${'${a['name']}'.toUpperCase()} FETCHED ]', style: AssimilisBrand.label(12, color: Hes.sysSoft))),
              if (l.isEmpty) const Padding(padding: EdgeInsets.fromLTRB(14, 0, 14, 20), child: Text('Nothing yet.')),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final x in l)
                    ListTile(
                      dense: true,
                      leading: Icon(x['ok'] == true ? Icons.check_circle_outline : Icons.block, size: 16, color: x['ok'] == true ? Hes.green : Hes.red),
                      title: Text('${AddonPerms.labels['${x['perm']}'] ?? x['perm']} · ${x['what']}', maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${_date((x['at'] as num?)?.toInt() ?? 0)}${x['result'] == null ? '' : ' · ${x['result']}'}${x['bytes'] == null ? '' : ' · ${((x['bytes'] as num) / 1024).ceil()} KB'}'),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ),
      backgroundColor: AssimilisBrand.panel,
      isScrollControlled: true,
    );
  }

  static String _date(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${t.day}/${t.month} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    _note.dispose();
    _evolve.dispose();
    super.dispose();
  }

  void _log(Map<String, dynamic> a) {
    final values = <String, dynamic>{..._vals};
    _text.forEach((k, c) {
      if (c.text.trim().isNotEmpty) values[k] = c.text.trim();
    });
    try {
      final msg = hes.addonLog(a, values, note: _note.text);
      for (final c in _text.values) {
        c.clear();
      }
      _note.clear();
      _vals.clear();
      Hes.toast(msg);
    } catch (err) {
      Hes.toast('$err'.replaceFirst('Invalid argument(s): ', ''));
    }
  }

  static String _autoLabel(String src) => switch (src) {
        'sleep_hours' => 'phone-down sleep (hours)',
        'sleep_minutes' => 'phone-down sleep (minutes)',
        'bed_hour' => 'time the phone went down',
        'wake_hour' => 'time you picked it up',
        'night_minutes' => 'phone use 00:00–05:00',
        'screen_minutes' => 'screen time',
        'pickups' => 'pickups',
        'unlocks' => 'unlocks',
        _ => src.startsWith('app:') ? 'minutes in ${src.substring(4)}' : 'minutes in ${src.substring(src.indexOf(':') + 1)} apps',
      };

  static String _ruleLine(Map r, List<Map> fs) {
    final when = switch ('${r['when']}') {
      'log' => 'After a log',
      'weekly' => 'Every ${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][(((r['weekday'] as num?) ?? 7).toInt() - 1).clamp(0, 6)]} at ${r['at']}',
      _ => 'Daily at ${r['at']}',
    };
    final c = r['if'];
    String cond = '';
    if (c is Map) {
      if (c['goal'] != null) {
        cond = c['goal'] == 'met' ? ', if the goal is met' : ', if the goal is missed';
      } else {
        final f = fs.where((f) => f['key'] == c['field']).firstOrNull;
        cond = ', if ${f?['label'] ?? c['field']} ${c['over'] == 'week' ? 'this week' : 'today'} ${c['op']} ${Addons.fmt(c['value'])}';
      }
    }
    return '$when$cond: ${r['do'] == 'quest' ? 'quest' : 'notice'} "${r['title']}"';
  }

  Widget _field(Map f) {
    final k = '${f['key']}';
    final label = '${f['label']}${f['unit'] == null ? '' : ' (${f['unit']})'}';
    switch ('${f['kind']}') {
      case 'check':
        return SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(label, style: AssimilisBrand.body(13)), value: _vals[k] == true, onChanged: (v) => setState(() => _vals[k] = v));
      case 'choice':
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label.toUpperCase(), style: AssimilisBrand.label(9)),
            Wrap(spacing: 6, children: [
              for (final o in ((f['options'] as List?) ?? const []))
                ChoiceChip(label: Text('$o'), selected: _vals[k] == o, onSelected: (s) => setState(() => s ? _vals[k] = o : _vals.remove(k))),
            ]),
          ]),
        );
      case 'rating':
        final mx = ((f['max'] as num?) ?? 10).toDouble();
        return Row(children: [
          SizedBox(width: 90, child: Text(label, style: AssimilisBrand.body(13))),
          Expanded(child: Slider(value: ((_vals[k] as num?) ?? mx / 2).toDouble(), max: mx, divisions: mx.round(), label: '${((_vals[k] as num?) ?? mx / 2).round()}', onChanged: (v) => setState(() => _vals[k] = v.round()))),
        ]);
      default:
        final c = _text.putIfAbsent(k, TextEditingController.new);
        final numeric = '${f['kind']}' != 'text';
        return TextField(
          controller: c,
          keyboardType: numeric ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
          decoration: InputDecoration(labelText: label, isDense: true),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      hes.rev.value;
      final a = _a;
      if (a == null) return const HesPage(title: 'Addon', body: HudNote('This addon was removed.'));
      final all = ((a['fields'] as List?) ?? const []).whereType<Map>().toList();
      final fs = all.where((f) => f['auto'] == null).toList();
      final autos = all.where((f) => f['auto'] != null).toList();
      final rules = ((a['rules'] as List?) ?? const []).whereType<Map>().toList();
      final items = ((a['items'] as List?) ?? const []).whereType<Map>().toList();
      final browser = a['kind'] == 'browser';
      final hasHtml = '${a['html'] ?? ''}'.isNotEmpty;
      final panel = addonPanel(hes.e, a);
      return PopScope(
        canPop: true,
        child: HesPage(
        title: '${a['name']}',
        subtitle: 'ADDON · v${a['version'] ?? 1} · ${'${a['domain'] ?? 'custom'}'.toUpperCase()}',
        actions: [
          if (hasHtml || browser)
            IconButton(tooltip: 'Play full screen', icon: const Icon(Icons.fullscreen, size: 22), onPressed: () => Get.to(() => AddonPlay(id: widget.id))),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert, size: 20),
            onSelected: (v) {
              switch (v) {
                case 'code':
                  Get.to(() => AddonCodePage(id: widget.id));
                case 'versions':
                  _versions(a);
                case 'up_claude' || 'up_codex':
                  _askUpgrade(a, v == 'up_codex' ? 'codex' : 'claude');
                default:
                  _export(a, v);
              }
            },
            itemBuilder: (_) => [
              if (hasHtml) const PopupMenuItem(value: 'code', child: Text('View / edit code')),
              const PopupMenuItem(value: 'versions', child: Text('Versions')),
              if (hasHtml) const PopupMenuItem(value: 'up_claude', child: Text('Ask Claude Code for an upgrade')),
              if (hasHtml) const PopupMenuItem(value: 'up_codex', child: Text('Ask Codex for an upgrade')),
              const PopupMenuItem(value: 'csv', child: Text('Export data (CSV)')),
              const PopupMenuItem(value: 'json', child: Text('Export everything (JSON)')),
              const PopupMenuItem(value: 'copy', child: Text('Copy data')),
              const PopupMenuItem(value: 'design', child: Text('Share design')),
            ],
          ),
          IconButton(
            tooltip: 'Remove addon',
            icon: const Icon(Icons.delete_outline, size: 20),
            onPressed: () async {
              final ok = await Get.dialog<bool>(AlertDialog(
                title: Text('Remove ${a['name']}?'),
                content: const Text('Its entries are deleted too.'),
                actions: [TextButton(onPressed: () => Get.back(result: false), child: const Text('KEEP')), TextButton(onPressed: () => Get.back(result: true), child: const Text('REMOVE'))],
              ));
              if (ok != true) return;
              hes.state.addons.remove(a);
              hes.e.event('system', 'Addon removed: ${a['name']}');
              hes.changed();
              Get.back();
            },
          ),
        ],
        body: ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 40), children: [
          if (hes.building[a['name']] case final job?)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(children: [
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 8),
                Text('BUILDER: $job', style: AssimilisBrand.label(10, color: Hes.gold)),
              ]),
            ),
          if (Addons.brokenWith(a) case final err?)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SysPanel(
                title: 'THIS SCREEN CRASHED',
                accent: Hes.red,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(err, style: AssimilisBrand.body(12, color: Hes.red)),
                  const SizedBox(height: 6),
                  FilledButton.icon(
                    icon: const Icon(Icons.build, size: 16),
                    onPressed: hes.building.containsKey(a['name']) ? null : () => Hes.toast(hes.startEdit(a, 'Fix this error so the app works.', error: err)),
                    label: const Text('FIX IT'),
                  ),
                ]),
              ),
            ),
          if (Upgrades(hes.state.ext).pendingFor('addon', '${a['name']}') case final u?)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SysPanel(
                title: 'UPGRADE PROPOSED',
                accent: Hes.gold,
                onTap: () => Get.to(() => UpgradeView(id: '${u['id']}')),
                child: Text('${u['by']}: ${'${u['why'] ?? ''}'.isEmpty ? 'a better version' : u['why']} (+${u['added']} −${u['removed']} lines). Tap to read the changes and decide.',
                    style: AssimilisBrand.body(12)),
              ),
            ),
          if (hasHtml || browser) Padding(padding: const EdgeInsets.only(bottom: 10), child: AddonScreen(addon: a)),
          if ((panel['sections'] as List).isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: HesCard(panel)),
          if (fs.isNotEmpty)
            SysPanel(
              title: 'LOG',
              accent: HesCard.accentOf('${a['accent']}'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final f in fs) Padding(padding: const EdgeInsets.only(bottom: 6), child: _field(f)),
                TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note (optional)', isDense: true)),
                const SizedBox(height: 10),
                FilledButton(onPressed: () => _log(a), child: const Text('LOG IT')),
                const SizedBox(height: 4),
                Text('Or just tell the Core ("had a coke"): it logs here by itself.', style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
              ]),
            ),
          if (autos.isNotEmpty) ...[
            const SizedBox(height: 10),
            SysPanel(
              title: 'FILLED BY THE PHONE',
              accent: Hes.sys,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final f in autos)
                  Text('${f['label']}${f['unit'] == null ? '' : ' (${f['unit']})'}: ${_autoLabel('${f['auto']}')}', style: AssimilisBrand.body(12)),
                const SizedBox(height: 4),
                Text('Updated every 15 minutes from Usage Access, a week back from when the addon was made.', style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
              ]),
            ),
          ],
          if (rules.isNotEmpty) ...[
            const SizedBox(height: 10),
            SysPanel(
              title: 'AUTOMATIONS',
              accent: Hes.purple,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final r in rules)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(_ruleLine(r, all), style: AssimilisBrand.body(12, color: r['last'] == hes.e.today ? Hes.green : AssimilisBrand.text)),
                  ),
                Text('Each runs at most once a day. Ask the Core in EVOLVE to add or change one.', style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
              ]),
            ),
          ],
          if (items.isNotEmpty) ...[
            const SizedBox(height: 10),
            SysPanel(
              title: 'CHECKLIST',
              accent: Hes.purple,
              child: Column(children: [
                for (final it in items)
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: it['done'] == true,
                    title: Text('${it['label']}', style: AssimilisBrand.body(13)),
                    onChanged: (v) {
                      it['done'] = v == true;
                      if (v == true) hes.announce(hes.e.logActivity('${a['name']}: ${it['label']}', StatId.DSC, xp: 8, coins: 4, statGain: 0.05), speak: false);
                      hes.changed();
                    },
                  ),
              ]),
            ),
          ],
          if (((a['perms'] as List?) ?? const []).isNotEmpty) ...[
            const SizedBox(height: 10),
            SysPanel(
              title: 'PERMISSIONS',
              accent: Hes.sys,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final p in (a['perms'] as List).map((x) => '$x'))
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(AddonPerms.labels[p] ?? p, style: AssimilisBrand.body(13)),
                    subtitle: Text(
                        '${AddonPerms.all[p] ?? p} · ${switch (AddonPerms.status(a, p)) { 'granted' => 'allowed', 'denied' => 'off', _ => 'asks the first time it is used' }}',
                        style: AssimilisBrand.label(9)),
                    value: AddonPerms.status(a, p) == 'granted',
                    onChanged: (v) => hes.addonPermission(a, p, v),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.receipt_long, size: 16),
                    onPressed: () => _fetchLog(a),
                    label: Text('WHAT IT FETCHED (${AddonGate(() => hes.state.ext).entries(addon: a).length})'),
                  ),
                ),
                Text('HES does every download for the add-on and logs it; each one has limits per minute and per day.', style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
              ]),
            ),
          ],
          const SizedBox(height: 10),
          SysPanel(
            title: 'EVOLVE',
            accent: Hes.gold,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(hasHtml ? 'Tell the builder what to change: new features, a different look, harder levels, a fix.' : 'Tell the System how this addon should change: a new field, another goal, a reminder, a chart, its own screen.', style: AssimilisBrand.label(10)),
              const SizedBox(height: 6),
              TextField(controller: _evolve, decoration: const InputDecoration(hintText: 'e.g. also track the time of day', isDense: true)),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () {
                  final t = _evolve.text.trim();
                  if (t.isEmpty) return;
                  _evolve.clear();
                  if (hasHtml) {
                    Hes.toast(hes.startEdit(a, t));
                  } else {
                    hes.send('Evolve my "${a['name']}" addon: $t');
                    Hes.toast('Sent to the Core. Watch for the EVOLUTION notice.');
                  }
                },
                child: const Text('EVOLVE'),
              ),
            ]),
          ),
        ]),
      ),
      );
    });
  }
}

/// An AI-written screen for one addon, in a web view with no network: a content policy blocks every load and
/// navigation is refused. Its only way out is the `HESAddon` bridge, each call checked and limited:
/// `hesLog(values, note)` (same checks as the form), `hesSave(data)` (its own storage, 256 KB),
/// `hesQuest(title, hours)` (3 a day), `hesNotify(title, body)` (5 a day), `hesAsk(question, callback)` (the AI, 60 a day),
/// `hesCopy`, `hesShare`, `hesSpeak`, `hesVibrate`, `hesSensors(cb)`, `hesData(addonName, cb)`, `hesFullscreen()`.
class AddonScreen extends StatefulWidget {
  final Map<String, dynamic> addon;
  final bool fill; // full screen: take all the room instead of sizing to the content
  const AddonScreen({super.key, required this.addon, this.fill = false});

  /// JSON that is safe inside a <script> block: no "</script>" or "<!--" can close it.
  static String safeJson(Object? data) => jsonEncode(data).replaceAll('<', r'\u003c').replaceAll('\u2028', r'\u2028').replaceAll('\u2029', r'\u2029');

  static const _csp = '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; style-src \'unsafe-inline\'; script-src \'unsafe-inline\'; img-src data: blob:; media-src data: blob:; worker-src blob:; font-src data:; connect-src \'none\'; form-action \'none\'">';

  /// The bridge, before any of the addon's own code runs.
  static String _prelude(String json) => '$_csp'
      '<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">'
      '<style>html,body{margin:0;background:#0b0d12;color:#e6edf3;font-family:monospace;-webkit-tap-highlight-color:transparent}</style>'
      '<script>window.HES=$json;'
      'function __hesPost(m){HESAddon.postMessage(JSON.stringify(m))}'
      'function hesLog(v,n){__hesPost({log:v||{},note:n||""})}'
      'function hesSave(d){window.HES.store=d;__hesPost({save:d===undefined?null:d})}'
      'function hesQuest(t,h){__hesPost({quest:String(t||""),hours:h||12})}'
      'function hesNotify(t,b){__hesPost({notify:String(t||""),body:String(b||"")})}'
      'var __hesCb={},__hesN=0;'
      'function __hesAsk(m,cb){var id=++__hesN;__hesCb[id]=cb;m.id=id;__hesPost(m)}'
      'function hesAsk(q,cb){__hesAsk({ask:String(q||"")},cb)}'
      'function hesSensors(cb){__hesAsk({sensors:1},cb)}'
      'function hesData(name,cb){__hesAsk({data:String(name||"")},cb)}'
      'function hesCopy(t){__hesPost({copy:String(t==null?"":t)})}'
      'function hesShare(t){__hesPost({share:String(t==null?"":t)})}'
      'function hesSpeak(t){__hesPost({speak:String(t==null?"":t)})}'
      'function hesVibrate(ms){__hesPost({vibrate:ms||40})}'
      'function hesFullscreen(){__hesPost({fullscreen:1})}'
      // Permissions: HES does the work (the page itself stays off the network) and answers with data or {error}.
      'function hesLocation(cb){__hesAsk({cap:"location"},cb)}'
      'function hesTile(z,x,y,cb){__hesAsk({cap:"tile",z:z,x:x,y:y},cb)}'
      'function hesImage(u,cb){__hesAsk({cap:"image",url:String(u||"")},cb)}'
      'function hesYoutube(q,cb){__hesAsk({cap:"youtube",q:String(q||"")},cb)}'
      'function hesOpenYoutube(u,cb){__hesAsk({cap:"youtube_open",url:String(u||"")},cb)}'
      'function hesCamera(cb){__hesAsk({cap:"camera"},cb)}'
      'function hesPickFile(cb,a){__hesAsk({cap:"file",accept:String(a||"")},cb)}'
      'function hesPermissions(cb){__hesAsk({perms:1},cb)}'
      // Offline Wi-Fi LAN + Bluetooth P2P multiplayer bridge (gated by "multiplayer" permission)
      'var __hesPeerCb={join:[],data:[],leave:[],room:[]};'
      'window.hesPeer={'
      'host:function(game,cb,code){__hesAsk({cap:"peer_host",game:String(game||""),code:String(code||"")},cb)},'
      'scan:function(cb){__hesAsk({cap:"peer_scan"},cb)},'
      'join:function(target,cb,port){__hesAsk({cap:"peer_join",target:String(target||""),port:port||0},cb)},'
      'send:function(obj,cb){__hesAsk({cap:"peer_send",data:obj||{}},cb||function(){})},'
      'leave:function(cb){__hesAsk({cap:"peer_leave"},cb||function(){})},'
      'onJoin:function(f){if(typeof f==="function")__hesPeerCb.join.push(f)},'
      'onData:function(f){if(typeof f==="function")__hesPeerCb.data.push(f)},'
      'onLeave:function(f){if(typeof f==="function")__hesPeerCb.leave.push(f)},'
      'onRoom:function(f){if(typeof f==="function")__hesPeerCb.room.push(f)}'
      '};'
      'function __hesPeerEvent(ev){try{if(!ev||!ev.event)return;var list=__hesPeerCb[ev.event]||[];for(var i=0;i<list.length;i++)list[i](ev);}catch(_){}}'
      // Popups (the "alerts" permission): shown at set times on top of any app, even when this screen is closed.
      'function hesAlert(s,cb){__hesAsk({cap:"alert",spec:s||{}},cb)}'
      'function hesAlertCancel(id,cb){__hesAsk({cap:"alert_cancel",alert:String(id||"")},cb)}'
      'function hesAlertBump(id,why,cb){__hesAsk({cap:"alert_bump",alert:String(id||""),why:String(why||"")},cb)}'
      'function hesAlerts(cb){__hesAsk({cap:"alerts"},cb)}'
      // HES's own powers. Each has its permission; what reaches other people shows the owner a card every time.
      'function __hesNo(){}'
      'function hesCalendar(days,cb){if(typeof days==="function"){cb=days;days=1}__hesAsk({cap:"calendar",days:days||1},cb)}'
      'function hesDo(a,cb){__hesAsk({cap:"do",action:a||{}},cb||__hesNo)}'
      'function hesLater(w,a,cb){__hesAsk({cap:"later",wait:w||{},action:a||{}},cb||__hesNo)}'
      'function hesRead(w,cb){__hesAsk({cap:"read",what:String(w||"")},cb)}'
      'function hesDriveSave(t,cb){__hesAsk({cap:"drive_save",text:String(t==null?"":t)},cb||__hesNo)}'
      'function hesDriveRead(cb){__hesAsk({cap:"drive_read"},cb)}'
      'function hesHome(t,o,cb){__hesAsk({cap:"home",text:String(t==null?"":t),accent:String((o&&o.accent)||"")},cb||__hesNo)}'
      'function hesBackground(min,cb){__hesAsk({cap:"background",every:min||0},cb||__hesNo)}'
      'function hesOnTick(f){window.__hesTick=f}'
      'function hesTell(name,d,cb){__hesAsk({tell:String(name||""),value:d===undefined?null:d},cb||__hesNo)}'
      'function hesOnMessage(f){window.__hesInbox=f;(window.HES.inbox||[]).forEach(function(m){try{f(m)}catch(_){}});if((window.HES.inbox||[]).length)__hesPost({inboxRead:1})}'
      // The live bridge: what the agent sees and how it acts. Taps are reported for every add-on, old ones too.
      'function hesState(s){__hesPost({live:1,state:s||{}})}'
      'function hesEvent(t,d){__hesPost({live:1,event:String(t||"event"),data:d===undefined?null:d})}'
      'function hesOnAction(f){window.__hesActor=f;__hesPost({live:1,acceptsActions:typeof f==="function"})}'
      'function __hesAction(id,a){try{var r=window.__hesActor?window.__hesActor(a):"no action handler";'
      'Promise.resolve(r).then(function(v){__hesPost({actionResult:id,value:String(v==null?"ok":v)})},function(e){__hesPost({actionResult:id,value:"error: "+e})})}'
      'catch(e){__hesPost({actionResult:id,value:"error: "+e})}}'
      'document.addEventListener("click",function(e){try{var t=e.target,s="";for(var i=0;t&&i<3&&!s;i++,t=t.parentElement){'
      's=(t.id?"#"+t.id+" ":"")+((t.getAttribute&&(t.getAttribute("data-sq")||t.getAttribute("aria-label")))||"")+" "+String(t.innerText||"").trim().slice(0,30);s=s.trim()}'
      '__hesPost({live:1,tap:s||(e.target&&e.target.tagName)||"screen"})}catch(_){}},true);'
      'function __hesReply(id,t){var c=__hesCb[id];delete __hesCb[id];if(typeof c==="function")c(t)}'
      'window.addEventListener("error",function(e){HESAddon.postMessage(JSON.stringify({error:String(e.message)+(e.lineno?" (line "+e.lineno+")":"")}))});'
      'window.addEventListener("unhandledrejection",function(e){HESAddon.postMessage(JSON.stringify({error:"Promise: "+String(e.reason)}))});'
      'window.addEventListener("load",function(){try{if(typeof hesRender==="function")hesRender(window.HES)}catch(e){HESAddon.postMessage(JSON.stringify({error:String(e)}))}'
      ';setTimeout(function(){HESAddon.postMessage(JSON.stringify({height:document.documentElement.scrollHeight}))},60)});'
      '</script>';

  static String? _threeJsCache;
  static String? _hesGfxCache;

  /// True when an addon declares the 3D runtime or references `THREE` / `HESGFX` in its HTML.
  static bool needs3dRuntime(Map<String, dynamic>? addon, String html) {
    final rt = addon?['runtime'];
    if (rt is List && rt.any((e) => '$e'.toLowerCase() == 'three' || '$e'.toLowerCase() == 'hesgfx')) return true;
    return html.contains('THREE.') || html.contains('THREE[') || html.contains('HESGFX.') || html.contains('window.THREE');
  }

  static Future<String> _load3dScripts() async {
    try {
      _threeJsCache ??= await rootBundle.loadString('assets/addon_runtime/three.min.js');
      _hesGfxCache ??= await rootBundle.loadString('assets/addon_runtime/hes-gfx.js');
      return '<script>${_threeJsCache!}</script><script>${_hesGfxCache!}</script>';
    } catch (_) {
      return '';
    }
  }

  /// The page the web view loads: a strict content policy, the data, the bridge, optional local 3D runtime,
  /// then the addon's HTML.
  static String page(Map<String, dynamic> data, String html, {String extraHeadScripts = ''}) {
    final pre = '${_prelude(safeJson(data))}$extraHeadScripts';
    final head = RegExp(r'<head(\s[^>]*)?>', caseSensitive: false).firstMatch(html);
    if (head != null) return html.replaceRange(head.end, head.end, pre);
    final root = RegExp(r'<html(\s[^>]*)?>', caseSensitive: false).firstMatch(html);
    if (root != null) return html.replaceRange(root.end, root.end, '<head><meta charset="utf-8">$pre</head>');
    return '<!DOCTYPE html><html><head><meta charset="utf-8">$pre</head><body>$html</body></html>';
  }

  @override
  // A browser add-on is a native web view HES drives (addon_browser.dart); every other add-on is its sandboxed HTML.
  State<AddonScreen> createState() => addon['kind'] == 'browser' ? AddonBrowserState() : _AddonScreenState();
}

class _AddonScreenState extends State<AddonScreen> {
  WebViewController? _web;
  StreamSubscription<Map<String, dynamic>>? _peerSub;
  StreamSubscription<String>? _mailSub;
  bool _usedPeer = false;
  double _height = 320;
  String _error = '';
  String _sig = '';
  bool _reported = false;
  bool _osm = false; // it drew OpenStreetMap tiles: HES shows the attribution too

  /// Changes only when this addon's own data does: other activity in HES must not reset a running screen.
  String get _now {
    final a = widget.addon;
    final en = (a['entries'] as List?) ?? const [];
    return '${a['version']}|${a['updatedAt']}|${en.length}|${en.isEmpty ? '' : jsonEncode((en.last as Map)['v'])}';
  }

  HesController get hes => HesController.to;

  @override
  void initState() {
    super.initState();
    if (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      _web = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFF0B0D12))
        ..setNavigationDelegate(NavigationDelegate(onNavigationRequest: (r) => r.url == 'about:blank' ? NavigationDecision.navigate : NavigationDecision.prevent))
        ..addJavaScriptChannel('HESAddon', onMessageReceived: _message);
      _peerSub = HesNative.peerEvents.listen((ev) {
        _usedPeer = true;
        _web?.runJavaScript('if(typeof __hesPeerEvent==="function")__hesPeerEvent(${AddonScreen.safeJson(ev)})');
      });
      _mailSub = hes.addonMail.stream.where((x) => x == _id).listen((_) async {
        await _web?.runJavaScript('window.HES.inbox=${AddonScreen.safeJson(widget.addon['inbox'] ?? const [])};if(window.__hesInbox)hesOnMessage(window.__hesInbox)');
      });
      AddonLive.instance.opened(_id, _name, _act);
      _load();
    } catch (_) {
      _web = null;
    }
  }

  Future<void> _load() async {
    _sig = _now;
    _reported = false;
    if (mounted && _error.isNotEmpty) setState(() => _error = '');
    final data = await hes.addonBridge(widget.addon);
    final html = '${widget.addon['html'] ?? ''}';
    final extra = AddonScreen.needs3dRuntime(widget.addon, html) ? await AddonScreen._load3dScripts() : '';
    if (!mounted) return;
    await _web?.loadHtmlString(AddonScreen.page(data, html, extraHeadScripts: extra));
  }

  Future<void> _rerender() async {
    _sig = _now;
    final data = await hes.addonBridge(widget.addon);
    await _web?.runJavaScript('window.HES=${AddonScreen.safeJson(data)};if(typeof hesRender==="function")hesRender(window.HES)');
  }

  void _reply(int id, Object? value) => _web?.runJavaScript('__hesReply($id,${AddonScreen.safeJson(value)})');

  String get _id => '${widget.addon['id'] ?? widget.addon['name']}';
  String get _name => '${widget.addon['name'] ?? 'Add-on'}';
  final Map<int, Completer<String>> _acts = {};
  int _actN = 0;

  /// The agent acts in this add-on (its hesOnAction handler answers).
  Future<String> _act(Map<String, dynamic> action) {
    final n = ++_actN;
    final c = Completer<String>();
    _acts[n] = c;
    _web?.runJavaScript('__hesAction($n,${AddonScreen.safeJson(action)})');
    return c.future.whenComplete(() => _acts.remove(n));
  }

  @override
  void dispose() {
    _peerSub?.cancel();
    _mailSub?.cancel();
    if (_usedPeer) unawaited(HesNative.peerLeave());
    AddonLive.instance.closed(_id);
    for (final c in _acts.values) {
      if (!c.isCompleted) c.complete('The add-on closed.');
    }
    super.dispose();
  }

  /// Another addon's data, for hesData (entries, totals, its saved data; never its code).
  Map<String, dynamic>? _other(String name) {
    final o = Addons(hes.e).find(name);
    if (o == null) return null;
    final d = Addons(hes.e).bridgeData(o);
    return {'addon': d['addon'], 'entries': d['entries'], 'today': d['today'], 'week': d['week'], 'store': o['store']};
  }

  void _message(JavaScriptMessage m) {
    try {
      final j = (jsonDecode(m.message) as Map).cast<String, dynamic>();
      final id = (j['id'] as num?)?.toInt();
      if (j['live'] != null) {
        AddonLive.instance.handle(_id, _name, j);
        return;
      }
      if (j['actionResult'] is num) {
        final c = _acts[(j['actionResult'] as num).toInt()];
        if (c != null && !c.isCompleted) c.complete('${j['value'] ?? 'ok'}');
        return;
      }
      if (j['height'] is num) {
        if (!widget.fill) setState(() => _height = (j['height'] as num).toDouble().clamp(160, 900));
      } else if (j['error'] != null) {
        final errMsg = '${j['error']}';
        SelfDebugger.instance.record('addon_js:${widget.addon['name'] ?? _id}', errMsg);
        setState(() => _error = errMsg);
        if (!_reported) {
          _reported = true;
          hes.addonError(widget.addon, errMsg);
        }
      } else if (j['log'] is Map) {
        Hes.toast(hes.addonLog(widget.addon, (j['log'] as Map).cast<String, dynamic>(), note: '${j['note'] ?? ''}'));
        _rerender();
      } else if (j.containsKey('save')) {
        Addons(hes.e).save(widget.addon, j['save']);
        AddonLive.instance.saved(_id, _name, j['save']);
        hes.changed(); // the page already has its data: no reload
      } else if (j['quest'] != null) {
        Hes.toast(Addons(hes.e).screenQuest(widget.addon, '${j['quest']}', hours: (j['hours'] as num?)?.toInt() ?? 12));
        hes.changed();
        _rerender();
      } else if (j['notify'] != null) {
        hes.announce([Addons(hes.e).screenNotice(widget.addon, '${j['notify']}', '${j['body'] ?? ''}')], speak: false);
        hes.changed();
      } else if (j['cap'] != null && id != null) {
        if (j['cap'] == 'tile' && !_osm) setState(() => _osm = true);
        hes.addonCapability(widget.addon, j).then((r) => _reply(id, r));
      } else if (j['tell'] != null && id != null) {
        _reply(id, hes.addonTell(widget.addon, '${j['tell']}', j['value']));
      } else if (j['inboxRead'] != null) {
        hes.addonInboxRead(widget.addon);
      } else if (j['perms'] != null && id != null) {
        _reply(id, AddonPerms.view(widget.addon));
      } else if (j['ask'] != null && id != null) {
        hes.addonAsk(widget.addon, '${j['ask']}').then((answer) => _reply(id, answer));
      } else if (j['sensors'] != null && id != null) {
        HesSenses.instance.read(maxAge: const Duration(seconds: 5)).then((s) {
          final m = Map<String, dynamic>.of(s ?? const {});
          if (AddonPerms.status(widget.addon, 'location') != 'granted') m.remove('location'); // where you are needs the permission
          _reply(id, m);
        });
      } else if (j['data'] != null && id != null) {
        _reply(id, _other('${j['data']}'));
      } else if (j['copy'] != null) {
        Clipboard.setData(ClipboardData(text: '${j['copy']}'));
        Hes.toast('Copied');
      } else if (j['share'] != null) {
        SharePlus.instance.share(ShareParams(text: '${j['share']}'));
      } else if (j['speak'] != null) {
        final t = '${j['speak']}';
        HesVoice.instance.say(t.length > 600 ? t.substring(0, 600) : t);
      } else if (j['vibrate'] != null) {
        final ms = (j['vibrate'] as num?)?.toInt() ?? 40;
        ms > 120 ? HapticFeedback.vibrate() : (ms > 50 ? HapticFeedback.mediumImpact() : HapticFeedback.lightImpact());
      } else if (j['fullscreen'] != null && !widget.fill) {
        Get.to(() => AddonPlay(id: '${widget.addon['id']}'));
      }
    } catch (err) {
      Hes.toast('$err'.replaceFirst('Invalid argument(s): ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_web == null) return const SizedBox.shrink();
    if (_sig != _now) WidgetsBinding.instance.addPostFrameCallback((_) => mounted && _sig != _now ? _load() : null);
    final view = WebViewWidget(controller: _web!);
    final err = _error.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.all(4),
            child: Row(children: [
              Expanded(child: Text('Screen error: $_error', maxLines: 2, overflow: TextOverflow.ellipsis, style: AssimilisBrand.label(9, color: Hes.red))),
              TextButton(
                onPressed: hes.building.containsKey(widget.addon['name']) ? null : () => Hes.toast(hes.startEdit(widget.addon, 'Fix this error so the app works.', error: _error)),
                child: const Text('FIX'),
              ),
            ]),
          );
    final osm = !_osm
        ? null
        : Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 6, 2),
              child: Text('Map data ${AddonPerms.osmAttribution}', style: AssimilisBrand.label(8, color: AssimilisBrand.faint)),
            ),
          );
    if (widget.fill) return Column(children: [Expanded(child: view), ?osm, ?err]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ClipRRect(borderRadius: BorderRadius.circular(6), child: SizedBox(height: _height, child: view)),
      ?osm,
      ?err,
    ]);
  }
}

/// An addon's screen alone, edge to edge: games and apps. Back (or the ✕) returns.
class AddonPlay extends StatefulWidget {
  final String id;
  const AddonPlay({super.key, required this.id});
  @override
  State<AddonPlay> createState() => _AddonPlayState();
}

class _AddonPlayState extends State<AddonPlay> {
  HesController get hes => HesController.to;
  Map<String, dynamic>? get _a => hes.state.addons.where((a) => a['id'] == widget.id).firstOrNull;

  @override
  void initState() {
    super.initState();
    final o = (_a?['screen'] as Map?)?['orientation'];
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (o == 'landscape') SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    if (o == 'portrait') SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = _a;
    return Scaffold(
      backgroundColor: const Color(0xFF0B0D12),
      body: a == null
          ? const Center(child: Text('This addon was removed.'))
          : Stack(children: [
              SafeArea(child: AddonScreen(addon: a, fill: true)),
              Positioned(
                top: MediaQuery.of(context).padding.top + 4,
                left: 0,
                right: 0,
                child: Center(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Get.back(),
                    onVerticalDragEnd: (d) {
                      if ((d.primaryVelocity ?? 0) > 120) Get.back();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xAA0B0D12),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Hes.sys.withValues(alpha: 0.35)),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Container(
                          width: 28,
                          height: 3,
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(2)),
                        ),
                        const SizedBox(width: 6),
                        Icon(Icons.close, color: Colors.white.withValues(alpha: 0.65), size: 13),
                      ]),
                    ),
                  ),
                ),
              ),
            ]),
    );
  }
}

/// The addon's code: read it, change it by hand, save as a new version (the old one is kept).
class AddonCodePage extends StatefulWidget {
  final String id;
  const AddonCodePage({super.key, required this.id});
  @override
  State<AddonCodePage> createState() => _AddonCodePageState();
}

class _AddonCodePageState extends State<AddonCodePage> {
  late final TextEditingController _code;
  List<String> _problems = const [];
  HesController get hes => HesController.to;
  Map<String, dynamic>? get _a => hes.state.addons.where((a) => a['id'] == widget.id).firstOrNull;

  @override
  void initState() {
    super.initState();
    _code = TextEditingController(text: '${_a?['html'] ?? ''}');
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _save() {
    final a = _a;
    if (a == null) return;
    final html = _code.text;
    final p = AddonBuilder.problems(html);
    setState(() => _problems = p);
    if (AddonBuilder.fatal(p)) {
      Hes.toast('Not saved: ${p.join('; ')}');
      return;
    }
    if (html == '${a['html'] ?? ''}') {
      Hes.toast('No changes.');
      return;
    }
    final f = Addons(hes.e).forge({'name': a['name'], 'html': html, 'why': 'edited by hand', 'builtBy': 'you (by hand)'}, exact: true);
    hes.changed();
    Hes.toast('Saved as v${f.addon['version']}. The old version is in Versions.');
  }

  @override
  Widget build(BuildContext context) {
    final a = _a;
    return HesPage(
      title: 'Code',
      subtitle: a == null ? '' : '${a['name']} · v${a['version'] ?? 1} · ${(_code.text.length / 1024).ceil()} KB',
      actions: [
        IconButton(
          tooltip: 'Copy all',
          icon: const Icon(Icons.copy, size: 20),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: _code.text));
            Hes.toast('Code copied');
          },
        ),
        IconButton(tooltip: 'Save', icon: const Icon(Icons.save_outlined, size: 20), onPressed: _save),
      ],
      body: Column(children: [
        if (_problems.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Text(_problems.join(' · '), style: AssimilisBrand.label(9, color: Hes.gold)),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: TextField(
              controller: _code,
              maxLines: null,
              expands: true,
              keyboardType: TextInputType.multiline,
              autocorrect: false,
              enableSuggestions: false,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11, height: 1.35, color: Color(0xFFE6EDF3)),
              decoration: const InputDecoration(border: OutlineInputBorder(), contentPadding: EdgeInsets.all(8)),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: Text('Or describe the change in EVOLVE and the builder writes it.', style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
        ),
      ]),
    );
  }
}

/// A CHAT OBJECT: a small live screen the Core drew inside its answer (a chart, a table, a card), run in the same
/// sandbox as addon screens. KEEP makes it an addon; IMPROVE keeps it and hands it to the builder, like EVOLVE.
class ChatObjectView extends StatelessWidget {
  final Map<String, dynamic> card;
  const ChatObjectView(this.card, {super.key});

  static const maxHtml = 24 * 1024;

  /// The object as an (uninstalled) addon map, made once per card so the web view keeps its state.
  static Map<String, dynamic> asAddon(Map<String, dynamic> card) {
    final cached = card['_addon'];
    if (cached is Map<String, dynamic>) return cached;
    var html = '${card['html'] ?? ''}';
    if (html.length > maxHtml) html = '<p style="padding:12px">This object was too big to show (over 24 KB).</p>';
    final title = '${card['title'] ?? 'Object'}'.trim();
    final a = <String, dynamic>{
      'id': 'obj-${html.hashCode.toUnsigned(32).toRadixString(36)}',
      'name': title.isEmpty ? 'Object' : title,
      'kind': 'object',
      'domain': 'object',
      'fields': <Map<String, dynamic>>[],
      'entries': <Map<String, dynamic>>[],
      'views': [
        {'kind': 'html'}
      ],
      'html': html,
      'store': card['data'],
      'version': 1,
    };
    card['_addon'] = a;
    return a;
  }

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    final a = asAddon(card);
    if ('${a['html']}'.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SysPanel(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${a['name']}'.toUpperCase(), style: AssimilisBrand.display(12, color: Hes.sysSoft)),
          const SizedBox(height: 6),
          AddonScreen(addon: a),
          Wrap(alignment: WrapAlignment.end, children: [
            TextButton(onPressed: () => keep(hes, card), child: const Text('KEEP')),
            TextButton(
              onPressed: () async {
                final change = await _ask(context);
                if (change == null || change.isEmpty) return;
                final kept = keep(hes, card, quiet: true);
                if (kept != null) Hes.toast(hes.startEdit(kept, change));
              },
              child: const Text('IMPROVE'),
            ),
            TextButton(
              onPressed: () async => Hes.toast(await hes.startUpgrade('', object: a)),
              child: Text(hes.state.settings.builder == 'codex' ? 'ASK CODEX' : 'ASK CLAUDE CODE'),
            ),
          ]),
        ]),
      ),
    );
  }

  /// Installs the object as an addon (System → Addons). Returns the installed addon.
  static Map<String, dynamic>? keep(HesController hes, Map<String, dynamic> card, {bool quiet = false}) {
    final a = asAddon(card);
    final have = Addons(hes.e).find('${a['name']}');
    if (have != null && '${have['html']}' == '${a['html']}') {
      if (!quiet) Hes.toast('${a['name']} is already in System → Addons.');
      return have;
    }
    try {
      final f = Addons(hes.e).forge({
        'name': a['name'],
        'kind': 'app',
        'domain': 'tools',
        'description': 'Kept from a chat answer',
        'fields': const [],
        'views': const [
          {'kind': 'html'}
        ],
        'html': a['html'],
        'why': 'kept from chat',
      }, exact: true);
      if (a['store'] != null) Addons(hes.e).save(f.addon, a['store']);
      hes.changed();
      if (!quiet) Hes.toast('${a['name']} is kept: System → Addons.');
      return f.addon;
    } catch (err) {
      Hes.toast('$err'.replaceFirst('Bad state: ', ''));
      return null;
    }
  }

  static Future<String?> _ask(BuildContext context) {
    final c = TextEditingController();
    return Get.dialog<String>(AlertDialog(
      title: const Text('Improve it'),
      content: TextField(controller: c, autofocus: true, maxLines: 3, decoration: const InputDecoration(hintText: 'e.g. add last month, show averages, make it a line chart')),
      actions: [
        TextButton(onPressed: () => Get.back(), child: const Text('CANCEL')),
        TextButton(onPressed: () => Get.back(result: c.text.trim()), child: const Text('IMPROVE')),
      ],
    ));
  }
}
