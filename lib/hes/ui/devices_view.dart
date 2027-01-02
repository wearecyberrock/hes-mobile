import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../brain/actions.dart';
import '../devices/buds.dart';
import '../devices/tv.dart';
import '../hes_controller.dart';
import 'hes_ui.dart';
import 'nearby_view.dart';
import 'self_pages.dart';

/// DEVICES: the phone next to yours, the TV, the earbuds and the laptop.
class HesDevicesView extends StatefulWidget {
  const HesDevicesView({super.key});
  @override
  State<HesDevicesView> createState() => _HesDevicesViewState();
}

class _HesDevicesViewState extends State<HesDevicesView> {
  HesController get hes => HesController.to;
  List<Tv>? found;
  String said = '', url = '';
  bool busy = false;

  Future<void> _do(String type, Map<String, dynamic> a) async {
    if (busy) return;
    setState(() => busy = true);
    final r = await hes.run(BrainAction(type, a), player: 'button').catchError((Object e) => '$e');
    if (!mounted) return;
    setState(() {
      busy = false;
      said = r ?? '';
      url = !TvPage.on ? '' : RegExp(r'http://\S+/\w+').firstMatch(said)?.group(0) ?? url;
    });
  }

  Future<void> _find() async {
    setState(() => busy = true);
    final l = await Tv.find().catchError((_) => <Tv>[]);
    if (!mounted) return;
    setState(() {
      busy = false;
      found = l;
      if (l.length == 1) hes.state.ext['tv'] = l.first.toJson();
      said = l.isEmpty ? 'I found no TV. It must be on, and on the same Wi-Fi as this phone.' : '';
    });
    hes.changed();
  }

  Widget _key(IconData i, String key, String tip) => IconButton(tooltip: tip, onPressed: busy ? null : () => _do('tv', {'do': key}), icon: Icon(i, color: Hes.sysSoft));

  Widget _remote(Tv t) => Column(children: [
        if (t.kind != 'cast')
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            _key(Icons.arrow_back, 'back', 'Back'),
            _key(Icons.keyboard_arrow_left, 'left', 'Left'),
            Column(children: [_key(Icons.keyboard_arrow_up, 'up', 'Up'), _key(Icons.radio_button_checked, 'ok', 'OK'), _key(Icons.keyboard_arrow_down, 'down', 'Down')]),
            _key(Icons.keyboard_arrow_right, 'right', 'Right'),
            _key(Icons.home_outlined, 'home', 'Home'),
          ]),
        Wrap(alignment: WrapAlignment.center, children: [
          _key(Icons.volume_down, 'voldown', 'Quieter'),
          _key(Icons.volume_off_outlined, 'mute', 'Mute'),
          _key(Icons.volume_up, 'volup', 'Louder'),
          _key(Icons.play_arrow, 'play', 'Play'),
          _key(Icons.pause, 'pause', 'Pause'),
          _key(Icons.power_settings_new, 'off', 'Off'),
        ]),
      ]);

  @override
  Widget build(BuildContext context) {
    final t = hes.tv, b = hes.buds, dim = AssimilisBrand.body(12.5, color: AssimilisBrand.muted);
    return HesPage(
      title: 'Devices',
      subtitle: 'Phones, TV, earbuds, laptop',
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 40), children: [
        if (busy) const LinearProgressIndicator(),
        if (said.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: SysPanel(child: SelectableText(said, style: AssimilisBrand.body(13.5)))),
        const SysHeader('Another phone'),
        Wrap(spacing: 8, children: [
          FilledButton.icon(onPressed: () => SelfView.open(const NearbyView()), icon: const Icon(Icons.bluetooth, size: 18), label: const Text('SEND')),
          OutlinedButton(onPressed: () => SelfView.open(const NearbyView(receive: true)), child: const Text('RECEIVE')),
        ]),
        const SysHeader('TV', color: Hes.blue),
        Text(t == null ? 'No TV yet. I can show my big screen on it and be its remote.' : '${t.name} (${Tv.kinds[t.kind]})', style: AssimilisBrand.body(14)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          if (t != null || TvPage.on) FilledButton(onPressed: busy ? null : () => _do('tv', {'do': TvPage.on ? 'hide' : 'show'}), child: Text(TvPage.on ? 'TAKE ME OFF' : 'SHOW ME ON IT')),
          OutlinedButton(onPressed: busy ? null : _find, child: Text(t == null ? 'FIND MY TV' : 'ANOTHER TV')),
          if (t == null && !TvPage.on) OutlinedButton(onPressed: busy ? null : () => _do('tv', {'do': 'show'}), child: const Text('LAPTOP ON HDMI')),
          TextButton(onPressed: busy ? null : () => _do('tv', {'do': 'mirror'}), child: const Text('MIRROR PHONE')),
          if (url.isNotEmpty)
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: url));
                Hes.toast('Copied.');
              },
              child: const Text('COPY ADDRESS'),
            ),
        ]),
        for (final x in found ?? const <Tv>[])
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: SysPanel(
              accent: x.ip == t?.ip ? Hes.green : Hes.sys,
              onTap: () => setState(() {
                hes.state.ext['tv'] = x.toJson();
                hes.changed();
              }),
              child: Text('${x.name} · ${Tv.kinds[x.kind]}', style: AssimilisBrand.body(14)),
            ),
          ),
        if (t != null) Padding(padding: const EdgeInsets.only(top: 6), child: _remote(t)),
        Text('The TV shows the time, what is next and your quests. Never messages, money, people or places.', style: dim),
        const SysHeader('Earbuds', color: Hes.green),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: Text('Talk to me in my earbuds', style: AssimilisBrand.body(14)), value: b.on, onChanged: (v) => _do('earbuds', {'on': '$v'})),
        if (b.on)
          for (final p in Buds.parts.entries) SwitchListTile(dense: true, contentPadding: const EdgeInsets.only(left: 12), title: Text(p.value, style: AssimilisBrand.body(13)), value: b.has(p.key), onChanged: (v) => _do('earbuds', {'part': p.key, 'on': '$v'})),
        Text('Hold the button on your earbuds to talk to me. The first time, Android asks who answers it: pick HES, Always. I say nothing out loud when they are off, and never read codes.', style: dim),
        const SysHeader('Read my messages out', color: Hes.green),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (k, t) in const [('always', 'OUT LOUD'), ('earbuds', 'ONLY IN EARBUDS'), ('off', 'ONLY WHEN I ASK')])
            ChoiceChip(label: Text(t), selected: hes.readAloudWhen == k, onSelected: (_) => _do('messages', {'do': 'aloud', 'when': k})),
        ]),
        Text('Ask any time: "read my messages", "what did Mom say", "read my chat with Sam". Out loud means also through the speaker, never in quiet hours.', style: dim),
        const SysHeader('Laptop', color: Hes.gold),
        Text('${hes.state.ext['laptopNow'] ?? 'What HES did on the laptop shows here once both use the Drive memory (System → Life, Drive).'}', style: AssimilisBrand.body(13.5)),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: busy ? null : () => _do('handoff', const {}), child: const Text('CARRY THIS TALK OVER TO THE LAPTOP')),
      ]),
    );
  }
}
