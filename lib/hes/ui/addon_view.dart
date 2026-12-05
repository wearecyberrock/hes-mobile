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

/// Every tracker the AI forged. Each one is data (fields, goal, views); this screen draws it from templates.
class AddonsView extends StatelessWidget {
  const AddonsView({super.key});
  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return HesPage(
      title: 'Addons',
      subtitle: 'TELL THE CORE WHAT TO TRACK',
      body: Obx(() {
        hes.rev.value;
        final list = hes.state.addons;
        if (list.isEmpty) {
          return const HudNote('No addons yet. Tell the Core what you want to track: "I need to watch my sugar", "track my water", '
              '"log my study hours". It designs the tracker, its goal and its screen, and keeps evolving it when you ask.');
        }
        final x = Addons(hes.e);
        return ListView(padding: const EdgeInsets.all(14), children: [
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
                        '${((a['entries'] as List?) ?? const []).length} entries · v${a['version'] ?? 1}${x.streak(a) > 0 ? ' · streak ${x.streak(a)}d' : ''}${'${a['html'] ?? ''}'.isNotEmpty ? ' · custom screen' : ''}',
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
      final msg = Addons(hes.e).log(a, values, note: _note.text);
      for (final c in _text.values) {
        c.clear();
      }
      _note.clear();
      _vals.clear();
      hes.changed();
      Hes.toast(msg);
    } catch (err) {
      Hes.toast('$err'.replaceFirst('Invalid argument(s): ', ''));
    }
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
      final fs = ((a['fields'] as List?) ?? const []).whereType<Map>().toList();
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
              Text('Tell the System how this addon should change: a new field, another goal, a chart, its own screen.', style: AssimilisBrand.label(10)),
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

/// An AI-written screen for one addon, in a web view with no network: a content policy blocks every load,
/// navigation is refused, and the only way out is `hesLog(...)`, which goes through the same checks as the form.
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
        'function hesLog(v,n){HESAddon.postMessage(JSON.stringify({log:v||{},note:n||""}))}'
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
  int _rev = -1;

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

  void _load() {
    _rev = hes.rev.value;
    _web?.loadHtmlString(AddonScreen.page(Addons(hes.e).bridgeData(widget.addon), '${widget.addon['html']}'));
  }

  void _message(JavaScriptMessage m) {
    try {
      final j = (jsonDecode(m.message) as Map).cast<String, dynamic>();
      if (j['height'] is num) {
        setState(() => _height = (j['height'] as num).toDouble().clamp(160, 900));
      } else if (j['error'] != null) {
        setState(() => _error = '${j['error']}');
      } else if (j['log'] is Map) {
        final msg = Addons(hes.e).log(widget.addon, (j['log'] as Map).cast<String, dynamic>(), note: '${j['note'] ?? ''}');
        hes.changed();
        Hes.toast(msg);
        _rev = hes.rev.value;
        _web?.runJavaScript('window.HES=${AddonScreen.safeJson(Addons(hes.e).bridgeData(widget.addon))};if(typeof hesRender==="function")hesRender(window.HES)');
      }
    } catch (err) {
      Hes.toast('$err'.replaceFirst('Invalid argument(s): ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_web == null) return const SizedBox.shrink();
    if (_rev != hes.rev.value) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _load() : null);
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
