import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:installed_apps/app_info.dart';

import '../engine/models.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import '../wahgwan/laptop_link.dart';
import 'hes_ui.dart';

/// FOCUS SHIELD: which apps the System guards, how (limit, until dailies, bedtime, always), Pacts and passes.
class GuardView extends StatefulWidget {
  const GuardView({super.key});
  @override
  State<GuardView> createState() => _GuardViewState();
}

class _GuardViewState extends State<GuardView> with WidgetsBindingObserver {
  bool _acc = true;
  bool _usage = true;
  Map<String, int> _used = const {};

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
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final a = await HesNative.accessibilityOn();
    final u = await HesNative.usageAccessOn();
    final used = await HesNative.usageToday();
    if (mounted) {
      setState(() {
        _acc = a;
        _usage = u;
        _used = used;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return HesPage(
      title: 'Focus Shield',
      subtitle: 'NOTICE 50% · VOICE 80% · DEBUFF 100% · CLOSE · LOCKOUT',
      fab: FloatingActionButton.small(backgroundColor: Hes.sys, onPressed: _addRule, child: const Icon(Icons.add, color: Colors.black)),
      body: Obx(() {
        hes.rev.value;
        final rules = hes.state.guardRules;
        return ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 110), children: [
          if (!_acc)
            _Warn('Phone Control is off. The shield cannot warn or close apps until you turn on "HES Phone Control" in Accessibility.', 'TURN ON', () async {
              await HesNative.openAccessibilitySettings();
            }),
          if (!_usage) _Warn('Usage Access lets HES count minutes even while it is closed.', 'ALLOW', HesNative.openUsageAccessSettings),
          Text(
            'Warnings climb as you use a shielded app: a notice, then the System speaks, then a 2-minute debuff, then it closes the app. '
            'Pacts lock a rule: loosening it waits ${GuardRule.pactCooldownMin} minutes. Phone, messages, camera and settings can never be shielded.',
            style: AssimilisBrand.label(10, color: AssimilisBrand.faint),
          ),
          const SizedBox(height: 10),
          const _LaptopShield(),
          const _WebShield(),
          const SizedBox(height: 10),
          for (final r in rules) _RuleCard(r, _used[r.packageName] ?? 0),
          if (rules.isEmpty) const HudNote('No shields yet. Tap + or tell the Core "limit TikTok to 20 minutes".'),
        ]);
      }),
    );
  }

  Future<void> _addRule() async {
    final apps = await hes.apps();
    final pick = await Get.to<AppInfo>(() => _AppPicker(apps.where((a) => !HesController.essential(a.packageName)).toList()));
    if (pick == null) return;
    if (hes.state.guardRules.any((r) => r.packageName == pick.packageName)) {
      Hes.toast('${pick.name} is already shielded.');
      return;
    }
    hes.state.guardRules.add(GuardRule(id: 'rule-${DateTime.now().millisecondsSinceEpoch}', packageName: pick.packageName, label: pick.name));
    hes.e.event('guard', 'Focus Shield on ${pick.name}');
    hes.changed();
    await hes.pushGuard();
  }
}

class _Warn extends StatelessWidget {
  final String text;
  final String action;
  final VoidCallback onTap;
  const _Warn(this.text, this.action, this.onTap);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: SysPanel(
          accent: Hes.red,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(text, style: AssimilisBrand.body(13)),
            Align(alignment: Alignment.centerRight, child: TextButton(onPressed: onTap, child: Text(action))),
          ]),
        ),
      );
}

class _RuleCard extends StatelessWidget {
  final GuardRule r;
  final int used;
  const _RuleCard(this.r, this.used);

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    final pending = r.pendingChange != null;
    final pass = (hes.passes[r.packageName] ?? 0) > DateTime.now().millisecondsSinceEpoch;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SysPanel(
        accent: r.enabled ? Hes.red : AssimilisBrand.faint,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(r.pact ? Icons.lock : Icons.shield_outlined, size: 18, color: r.enabled ? Hes.red : AssimilisBrand.faint),
            const SizedBox(width: 8),
            Expanded(child: Text(r.label, style: AssimilisBrand.display(14))),
            Switch(
              value: r.enabled,
              onChanged: (v) {
                final msg = hes.e.updateGuardRule(r, enabled: v);
                if (msg != null) Hes.toast(msg);
                hes.changed();
                hes.pushGuard();
              },
            ),
          ]),
          if (r.mode == GuardMode.dailyLimit) ...[
            Row(children: [
              Expanded(child: HudBar(r.dailyLimitMin == 0 ? 1 : used / r.dailyLimitMin, color: used >= r.dailyLimitMin ? Hes.red : Hes.sys, height: 4)),
              const SizedBox(width: 8),
              Text('$used / ${r.dailyLimitMin} min', style: AssimilisBrand.label(10)),
            ]),
            const SizedBox(height: 6),
          ],
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final m in GuardMode.values)
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                label: Text(_modeLabel(m), style: AssimilisBrand.label(9, color: AssimilisBrand.text)),
                selected: r.mode == m,
                onSelected: (_) {
                  final msg = hes.e.updateGuardRule(r, mode: m);
                  if (msg != null) Hes.toast(msg);
                  hes.changed();
                  hes.pushGuard();
                },
              ),
          ]),
          if (r.mode == GuardMode.dailyLimit)
            Row(children: [
              Text('LIMIT', style: AssimilisBrand.label(10)),
              Expanded(
                child: Slider(
                  value: r.dailyLimitMin.clamp(5, 180).toDouble(),
                  min: 5,
                  max: 180,
                  divisions: 35,
                  label: '${r.dailyLimitMin} min',
                  onChanged: (v) {
                    final msg = hes.e.updateGuardRule(r, dailyLimitMin: v.round());
                    if (msg != null) Hes.toast(msg);
                    hes.changed();
                  },
                  onChangeEnd: (_) => hes.pushGuard(),
                ),
              ),
            ]),
          if (r.mode == GuardMode.bedtime)
            Text('Locked ${r.bedtimeStart} to ${r.bedtimeEnd}', style: AssimilisBrand.label(10)),
          if (pending)
            Row(children: [
              Expanded(child: Text('Pact cooldown: change applies ${GuardRule.pactCooldownMin} min after the request.', style: AssimilisBrand.label(10, color: Hes.gold))),
              TextButton(
                onPressed: () {
                  hes.e.cancelPactChange(r);
                  hes.changed();
                },
                child: const Text('KEEP RULE'),
              ),
            ]),
          Row(children: [
            Checkbox(
              value: r.pact,
              onChanged: (v) {
                final msg = hes.e.updateGuardRule(r, pact: v == true); // ending a Pact is itself a loosening
                if (v == true) hes.e.event('guard', 'Pact sealed on ${r.label}');
                if (msg != null) Hes.toast(msg);
                hes.changed();
              },
            ),
            Text('PACT', style: AssimilisBrand.label(10, color: r.pact ? Hes.gold : AssimilisBrand.muted)),
            const Spacer(),
            if (r.enabled)
              TextButton.icon(
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size(0, 36)),
                onPressed: pass
                    ? null
                    : () {
                        final err = hes.buyPass(r);
                        Hes.toast(err ?? '15-minute pass for ${r.label}.');
                      },
                icon: const Icon(Icons.confirmation_number_outlined, size: 15),
                label: Text(pass ? 'PASS ON' : 'PASS ${r.unlockCost}', softWrap: false),
              ),
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 18, color: AssimilisBrand.faint),
              onPressed: () {
                if (r.pact) {
                  Hes.toast('A Pact rule cannot be deleted. Turn the Pact off first (it waits ${GuardRule.pactCooldownMin} min).');
                  return;
                }
                hes.state.guardRules.remove(r);
                hes.changed();
                hes.pushGuard();
              },
            ),
          ]),
        ]),
      ),
    );
  }

  static String _modeLabel(GuardMode m) => switch (m) {
        GuardMode.dailyLimit => 'DAILY LIMIT',
        GuardMode.untilQuestsDone => 'UNTIL DAILIES DONE',
        GuardMode.bedtime => 'BEDTIME',
        GuardMode.always => 'ALWAYS',
      };
}

class _AppPicker extends StatefulWidget {
  final List<AppInfo> apps;
  const _AppPicker(this.apps);
  @override
  State<_AppPicker> createState() => _AppPickerState();
}

class _AppPickerState extends State<_AppPicker> {
  String q = '';
  @override
  Widget build(BuildContext context) {
    final list = widget.apps.where((a) => q.isEmpty || a.name.toLowerCase().contains(q)).toList();
    return HesPage(
      title: 'Choose app',
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(autofocus: true, decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search apps'), onChanged: (v) => setState(() => q = v.toLowerCase())),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: list.length,
            itemBuilder: (_, i) => ListTile(
              leading: list[i].icon == null ? const Icon(Icons.apps) : Image.memory(list[i].icon!, width: 32, height: 32),
              title: Text(list[i].name),
              subtitle: Text(list[i].packageName, style: AssimilisBrand.label(9)),
              onTap: () => Get.back(result: list[i]),
            ),
          ),
        ),
      ]),
    );
  }
}

/// WEBSITE SHIELD: adult sites (on by default, 24 h to turn off), the player's own sites, and a network filter tip.
/// Whether the laptop holds the same rules (LaptopShield).
class _LaptopShield extends StatefulWidget {
  const _LaptopShield();
  @override
  State<_LaptopShield> createState() => _LaptopShieldState();
}

class _LaptopShieldState extends State<_LaptopShield> {
  bool? _paired;

  @override
  void initState() {
    super.initState();
    LaptopLink.instance.paired.then((v) {
      if (mounted) setState(() => _paired = v);
    });
  }

  @override
  Widget build(BuildContext context) => _paired == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SysPanel(
            accent: _paired! ? Hes.sys : AssimilisBrand.faint,
            child: Row(children: [
              Icon(Icons.laptop, size: 18, color: _paired! ? Hes.sys : AssimilisBrand.faint),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _paired!
                      ? 'Your laptop holds these rules too. Minutes there count here, and open quests lock it in the evening.'
                      : 'Pair your laptop in the Wahgwan tab and these rules hold there too.',
                  style: AssimilisBrand.body(12),
                ),
              ),
            ]),
          ),
        );
}

class _WebShield extends StatelessWidget {
  const _WebShield();

  static const familyDns = 'family.cloudflare-dns.com';

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    final w = hes.state.settings;
    final pendingOff = w.adultOffRequestedAt;
    final offAt = pendingOff == null ? null : DateTime.fromMillisecondsSinceEpoch(pendingOff).add(const Duration(hours: 24));
    Future<void> apply(String? msg) async {
      hes.changed();
      await hes.pushGuard();
      if (msg != null) Hes.toast(msg);
    }

    return SysPanel(
      accent: w.blockAdultSites ? Hes.red : AssimilisBrand.faint,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.public_off, size: 18, color: w.blockAdultSites ? Hes.red : AssimilisBrand.faint),
          const SizedBox(width: 8),
          Expanded(child: Text('Website Shield', style: AssimilisBrand.display(14))),
        ]),
        const SizedBox(height: 4),
        Text('Works in Samsung Internet, Chrome, Firefox, Edge, Brave, Opera and more: a blocked address is sent back and covered.',
            style: AssimilisBrand.label(10, color: AssimilisBrand.faint)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text('Block adult & hentai sites', style: AssimilisBrand.body(13)),
          subtitle: Text(
            offAt != null ? 'Turns off ${offAt.month}/${offAt.day} ${offAt.hour.toString().padLeft(2, '0')}:${offAt.minute.toString().padLeft(2, '0')}. Switch on to cancel.' : 'Turning it off waits 24 hours.',
            style: AssimilisBrand.label(10, color: offAt != null ? Hes.gold : AssimilisBrand.faint),
          ),
          value: w.blockAdultSites && offAt == null,
          onChanged: (v) => apply(hes.e.setAdultFilter(v)),
        ),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final d in w.blockedSites)
            InputChip(
              label: Text(d, style: AssimilisBrand.label(11)),
              onDeleted: () => apply(hes.e.unblockSite(d)),
            ),
          ActionChip(
            avatar: const Icon(Icons.add, size: 16),
            label: Text('Block a site', style: AssimilisBrand.label(11)),
            onPressed: () async {
              final c = TextEditingController();
              final site = await Get.dialog<String>(AlertDialog(
                title: const Text('Block a website'),
                content: TextField(controller: c, autofocus: true, keyboardType: TextInputType.url, decoration: const InputDecoration(hintText: 'reddit.com')),
                actions: [
                  TextButton(onPressed: () => Get.back<String>(), child: const Text('CANCEL')),
                  FilledButton(onPressed: () => Get.back(result: c.text), child: const Text('BLOCK')),
                ],
              ));
              if (site != null && site.trim().isNotEmpty) await apply(hes.e.blockSite(site));
            },
          ),
        ]),
        const SizedBox(height: 8),
        Text('Stronger: also filter at the network level, so apps with their own browsers are covered too. In Settings → Connections → '
            'More connection settings → Private DNS, choose "Private DNS provider hostname" and paste $familyDns.',
            style: AssimilisBrand.label(10, color: AssimilisBrand.faint)),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () async {
              await Clipboard.setData(const ClipboardData(text: familyDns));
              Hes.toast('Copied $familyDns. Paste it in Private DNS.');
              await HesNative.openWirelessSettings();
            },
            child: const Text('COPY & OPEN SETTINGS'),
          ),
        ),
      ]),
    );
  }
}
