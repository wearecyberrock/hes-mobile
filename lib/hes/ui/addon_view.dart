import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../engine/addons.dart';
import '../engine/engine.dart';
import '../engine/models.dart';
import '../hes_controller.dart';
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
            const HudNote('No addons yet. Tell the Core what you need: "I need to watch my sugar", "track my water", "a study planner with '
                'a 25-minute timer", "flashcards for my Spanish words". It designs the tool (fields, goal, reminders, even its own screen) '
                'and keeps evolving it when you ask. Or let it look at your phone data and suggest some.'),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(children: [
              Expanded(
                child: FilledButton.icon(
                  icon: const Icon(Icons.auto_awesome, size: 18),
                  onPressed: hes.suggesting.value ? null : () async => Hes.toast(await hes.suggestAddons()),
                  label: Text(hes.suggesting.value ? 'THINKING…' : 'SUGGEST FROM MY DATA'),
                ),
              ),
            ]),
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
                  if ('${a['description'] ?? ''}'.isNotEmpty) Text('${a['description']}', style: AssimilisBrand.label(10)),
                  if (x.goalStatus(a) case final g?)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(g.line, style: AssimilisBrand.body(12, color: g.ok ? Hes.green : Hes.red)),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                        '${((a['entries'] as List?) ?? const []).length} entries · v${a['version'] ?? 1}${x.streak(a) > 0 ? ' · streak ${x.streak(a)}d' : ''}${'${a['html'] ?? ''}'.isNotEmpty ? ' · custom screen' : ''}${((a['fields'] as List?) ?? const []).any((f) => f is Map && f['auto'] != null) ? ' · auto' : ''}${((a['rules'] as List?) ?? const []).isNotEmpty ? ' · ${(a['rules'] as List).length} automations' : ''}',
                        style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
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
      final hasHtml = '${a['html'] ?? ''}'.isNotEmpty;
      final panel = addonPanel(hes.e, a);
      return HesPage(
        title: '${a['name']}',
        subtitle: 'ADDON · v${a['version'] ?? 1} · ${'${a['domain'] ?? 'custom'}'.toUpperCase()}',
        actions: [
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
          if (hasHtml) Padding(padding: const EdgeInsets.only(bottom: 10), child: AddonScreen(addon: a)),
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
          const SizedBox(height: 10),
          SysPanel(
            title: 'EVOLVE',
            accent: Hes.gold,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Tell the System how this addon should change: a new field, another goal, a reminder, a chart, its own screen.', style: AssimilisBrand.label(10)),
              const SizedBox(height: 6),
              TextField(controller: _evolve, decoration: const InputDecoration(hintText: 'e.g. also track the time of day', isDense: true)),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () {
                  final t = _evolve.text.trim();
                  if (t.isEmpty) return;
                  _evolve.clear();
                  hes.send('Evolve my "${a['name']}" addon: $t');
                  Hes.toast('Sent to the Core. Watch for the EVOLUTION notice.');
                },
                child: const Text('EVOLVE'),
              ),
            ]),
          ),
        ]),
      );
    });
  }
}

/// An AI-written screen for one addon, in a web view with no network: a content policy blocks every load and
/// navigation is refused. Its only way out is the `HESAddon` bridge, each call checked and limited:
/// `hesLog(values, note)` (same checks as the form), `hesSave(data)` (its own storage, 32 KB),
/// `hesQuest(title, hours)` (2 a day), `hesNotify(title, body)` (3 a day), `hesAsk(question, callback)` (the AI, 20 a day).
class AddonScreen extends StatefulWidget {
  final Map<String, dynamic> addon;
  const AddonScreen({super.key, required this.addon});

  /// JSON that is safe inside a <script> block: no "</script>" or "<!--" can close it.
  static String safeJson(Object? data) => jsonEncode(data).replaceAll('<', r'\u003c').replaceAll('\u2028', r'\u2028').replaceAll('\u2029', r'\u2029');

  /// The page the web view loads: a strict content policy, the data, the bridge, then the AI's HTML.
  static String page(Map<String, dynamic> data, String html) {
    final json = safeJson(data);
    return '<!DOCTYPE html><html><head><meta charset="utf-8">'
        '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; style-src \'unsafe-inline\'; script-src \'unsafe-inline\'; img-src data:; font-src data:; connect-src \'none\'; form-action \'none\'">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        '<style>html,body{margin:0;background:#0b0d12;color:#e6edf3;font-family:monospace}</style>'
        '<script>window.HES=$json;'
        'function __hesPost(m){HESAddon.postMessage(JSON.stringify(m))}'
        'function hesLog(v,n){__hesPost({log:v||{},note:n||""})}'
        'function hesSave(d){window.HES.store=d;__hesPost({save:d===undefined?null:d})}'
        'function hesQuest(t,h){__hesPost({quest:String(t||""),hours:h||12})}'
        'function hesNotify(t,b){__hesPost({notify:String(t||""),body:String(b||"")})}'
        'var __hesCb={},__hesN=0;'
        'function hesAsk(q,cb){var id=++__hesN;__hesCb[id]=cb;__hesPost({ask:String(q||""),id:id})}'
        'function __hesReply(id,t){var c=__hesCb[id];delete __hesCb[id];if(typeof c==="function")c(t)}'
        'window.addEventListener("error",function(e){HESAddon.postMessage(JSON.stringify({error:String(e.message)}))});'
        'window.addEventListener("load",function(){try{if(typeof hesRender==="function")hesRender(window.HES)}catch(e){HESAddon.postMessage(JSON.stringify({error:String(e)}))}'
        ';setTimeout(function(){HESAddon.postMessage(JSON.stringify({height:document.documentElement.scrollHeight}))},60)});'
        '</script></head><body>$html</body></html>';
  }

  @override
  State<AddonScreen> createState() => _AddonScreenState();
}

class _AddonScreenState extends State<AddonScreen> {
  WebViewController? _web;
  double _height = 320;
  String _error = '';
  String _sig = '';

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
      _load();
    } catch (_) {
      _web = null;
    }
  }

  Future<void> _load() async {
    _sig = _now;
    final data = await hes.addonBridge(widget.addon);
    if (!mounted) return;
    await _web?.loadHtmlString(AddonScreen.page(data, '${widget.addon['html']}'));
  }

  Future<void> _rerender() async {
    _sig = _now;
    final data = await hes.addonBridge(widget.addon);
    await _web?.runJavaScript('window.HES=${AddonScreen.safeJson(data)};if(typeof hesRender==="function")hesRender(window.HES)');
  }

  void _message(JavaScriptMessage m) {
    try {
      final j = (jsonDecode(m.message) as Map).cast<String, dynamic>();
      if (j['height'] is num) {
        setState(() => _height = (j['height'] as num).toDouble().clamp(160, 900));
      } else if (j['error'] != null) {
        setState(() => _error = '${j['error']}');
      } else if (j['log'] is Map) {
        Hes.toast(hes.addonLog(widget.addon, (j['log'] as Map).cast<String, dynamic>(), note: '${j['note'] ?? ''}'));
        _rerender();
      } else if (j.containsKey('save')) {
        Addons(hes.e).save(widget.addon, j['save']);
        hes.changed(); // the page already has its data: no reload
      } else if (j['quest'] != null) {
        Hes.toast(Addons(hes.e).screenQuest(widget.addon, '${j['quest']}', hours: (j['hours'] as num?)?.toInt() ?? 12));
        hes.changed();
        _rerender();
      } else if (j['notify'] != null) {
        hes.announce([Addons(hes.e).screenNotice(widget.addon, '${j['notify']}', '${j['body'] ?? ''}')], speak: false);
        hes.changed();
      } else if (j['ask'] != null && j['id'] is num) {
        final id = (j['id'] as num).toInt();
        hes.addonAsk(widget.addon, '${j['ask']}').then((answer) {
          _web?.runJavaScript('__hesReply($id,${AddonScreen.safeJson(answer)})');
        });
      }
    } catch (err) {
      Hes.toast('$err'.replaceFirst('Invalid argument(s): ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_web == null) return const SizedBox.shrink();
    if (_sig != _now) WidgetsBinding.instance.addPostFrameCallback((_) => mounted && _sig != _now ? _load() : null);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ClipRRect(borderRadius: BorderRadius.circular(6), child: SizedBox(height: _height, child: WebViewWidget(controller: _web!))),
      if (_error.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('Screen error: $_error. Ask the Core to fix it in EVOLVE.', style: AssimilisBrand.label(9, color: Hes.red)),
        ),
    ]);
  }
}
