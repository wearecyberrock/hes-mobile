import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';

import '../../assimilis/a2a/devices_view.dart';
import '../../assimilis/links/hermes_link.dart';
import '../../views/cluster_view.dart';
import '../../views/model_view.dart';
import '../../views/server_view.dart';
import '../../workstation/app/theme/app_theme.dart';
import '../../workstation/features/gallery/ui/gallery_screen.dart';
import '../../workstation/features/settings/ui/mcp_settings_screen.dart';
import '../engine/engine.dart';
import '../engine/models.dart';
import '../engine/plan.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import '../phone/auto_mode.dart';
import '../sync/hes_update.dart';
import 'addon_view.dart';
import 'auto_view.dart';
import 'connectors_view.dart';
import 'brain_view.dart';
import 'guard_view.dart';
import '../engine/biometric_raids.dart';
import '../engine/icm_memory.dart';
import '../engine/overlay_engine.dart';
import '../engine/script_engine.dart';
import '../engine/upgrades.dart';
import 'boss_raid_view.dart';
import '../engine/wake_scan.dart';
import 'alarm_ring.dart';
import 'growth_view.dart';
import 'life_view.dart';
import 'money_view.dart';
import 'team_view.dart';
import 'desk_view.dart';
import 'devices_view.dart';
import 'places_view.dart';
import 'hes_ui.dart';
import 'launcher_view.dart';
import 'memory_vault_view.dart';
import 'onboarding_view.dart';
import 'overlay_studio_view.dart';
import 'phone_views.dart';
import 'plan_view.dart';
import 'script_studio_view.dart';
import 'system_health_view.dart';
import 'popups_view.dart';
import 'upgrades_view.dart';
import 'linux_view.dart';
import 'self_pages.dart';

/// SYSTEM: Holographic Command Center — flagship Bento Grid + categorized organs. Fog of War hides locked features.
class SystemTab extends StatelessWidget {
  const SystemTab({super.key});

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return Obx(() {
      hes.rev.value;
      final e = hes.e;
      Widget bento(IconData i, String title, String metric, Color color, Widget Function() page) => SysPanel(
            accent: color,
            padding: const EdgeInsets.all(11),
            onTap: () => SelfView.open(page()),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(i, color: color, size: 19),
                const Spacer(),
                Icon(Icons.arrow_outward, color: color.withValues(alpha: 0.65), size: 14),
              ]),
              const SizedBox(height: 8),
              Text(title.toUpperCase(), style: AssimilisBrand.label(10, color: AssimilisBrand.text, w: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              Text(metric, style: AssimilisBrand.label(8.5, color: color), maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          );

      Widget tile(IconData i, String t, String sub, Widget Function() page, {HesFeature? f, Color color = Hes.sysSoft}) {
        final locked = f != null && !e.unlocked(f);
        return Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: SysPanel(
            accent: locked ? AssimilisBrand.faint : color,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            onTap: locked ? () => Hes.toast('$t unlocks in ${e.daysUntil(f)} days.') : () => SelfView.open(page()),
            child: Row(children: [
              Icon(locked ? Icons.lock_outline : i, color: locked ? AssimilisBrand.faint : color, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.toUpperCase(), style: AssimilisBrand.label(11, color: locked ? AssimilisBrand.faint : AssimilisBrand.text, w: FontWeight.w700)),
                  Text(locked ? 'Unlocks in ${e.daysUntil(f)} days' : sub, style: AssimilisBrand.label(9, color: AssimilisBrand.muted)),
                ]),
              ),
              const Icon(Icons.chevron_right, color: AssimilisBrand.faint, size: 18),
            ]),
          ),
        );
      }

      final shields = hes.state.guardRules.where((r) => r.enabled).length;
      final alarms = hes.state.alarms.where((a) => a.enabled).length;
      final factsCount = IcmMemory(hes.state).facts.length;
      final sb = SoulBodyProfile(hes.state.ext);
      final overlaysCount = OverlayEngine(hes.state.ext).all.length;
      final scriptsCount = ScriptEngine(hes.state.ext).all.length;
      final activeRaids = BiometricRaidEngine(hes.state.ext).activeRaids.length;
      final pendingUpgrades = Upgrades(hes.state.ext).pending.length;

      return ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 100), children: [
        const SysHeader('Command organs', color: Hes.sys),
        Row(children: [
          Expanded(child: bento(Icons.memory, 'Memory & Soul', '$factsCount fact${factsCount == 1 ? '' : 's'} · ${sb.filledCount}/${sb.totalFields}', Hes.gold, () => const MemoryVaultView())),
          const SizedBox(width: 8),
          Expanded(child: bento(Icons.layers_outlined, 'Popups & Code', '$overlaysCount overlay${overlaysCount == 1 ? '' : 's'} · paste', Hes.sys, () => const OverlayStudioView())),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: bento(Icons.auto_mode, 'Follow-Me Scripts', '$scriptsCount saved macro${scriptsCount == 1 ? '' : 's'}', Hes.green, () => const ScriptStudioView())),
          const SizedBox(width: 8),
          Expanded(child: bento(Icons.watch, 'Watch & Raids', activeRaids > 0 ? '$activeRaids LIVE RAID' : 'HR Boss · Haptics', activeRaids > 0 ? Hes.red : Hes.gold, () => const BossRaidView())),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: bento(Icons.terminal, 'Built-in Linux', 'Ubuntu · xterm · Pack', Hes.purple, () => const LinuxView())),
          const SizedBox(width: 8),
          Expanded(child: bento(Icons.monitor_heart_outlined, 'Health & Orb', hes.wakeWordOn.value ? 'HEY HES ON · HUD' : 'Orb · Wake · Debug', Hes.sysSoft, () => const SystemHealthView())),
        ]),

        const SizedBox(height: 8),
        tile(Icons.calendar_month, 'Plan', '${Plan(e).on ? '${Plan(e).modeName(Plan(e).mode)} day · ' : ''}Today · calendar · timetable · skills · gym · library', () => const PlanView(), color: Hes.gold),
        const SysHeader('AI, brains & connections', color: Hes.purple),
        tile(Icons.psychology_outlined, 'Brain & Voice', 'Unified model router · Assimilis, ChatGPT, CLIs, Local GGUF & Lending, Fish voice', () => const BrainView(), color: Hes.sys),
        tile(Icons.favorite_outline, 'Life', 'People who matter, decisions, messages from past you, memory in Drive', () => const LifeView(), color: Hes.gold),
        tile(Icons.groups_outlined, 'Operations', 'My team, what they did and why, undo, lessons, the weekly exam', () => const TeamView(), color: Hes.purple),
        tile(Icons.hub_outlined, 'Connected apps', 'Embedded Composio 1-tap OAuth · Gmail, Drive, GitHub, Slack, Notion (250+)', () => const ConnectorsView(), color: Hes.green),
        tile(Icons.memory_outlined, 'Compute, MCP & Media', 'MCP Servers · Local Models · AI Gallery · A2A Mesh · RAM Cluster · LAN Server', () => const ComputeHubView(), color: Hes.purple),
        tile(Icons.extension_outlined, 'Addons', '${hes.state.addons.length} built · forged on demand (3D games, tools, tutors)${hes.building.isEmpty ? '' : ' · building ${hes.building.length}'}', () => const AddonsView(), f: HesFeature.addons, color: Hes.sys),
        tile(Icons.upgrade, 'Upgrades', pendingUpgrades == 0 ? 'Claude Code / Codex propose better add-ons and skills; you approve' : '$pendingUpgrades waiting for you · inspect & approve', () => const UpgradesView(), f: HesFeature.addons, color: pendingUpgrades == 0 ? Hes.sysSoft : Hes.gold),
        tile(Icons.cloud_sync_outlined, 'Sync to Assimilis', 'Dated ICM snapshots to your Assimilis workspace', () => const SyncView()),

        const SysHeader('RPG & discipline', color: Hes.gold),
        tile(Icons.trending_up, 'Growth', 'How you follow through · patterns · stat tests · old you, new you', () => const GrowthView(), color: Hes.gold),
        tile(Icons.payments_outlined, 'Money', 'What came in, what went out, budgets, subscriptions', () => const MoneyView(), color: Hes.green),
        tile(Icons.shield_outlined, 'Focus Shield', '$shields app${shields == 1 ? '' : 's'} guarded · warnings, closes, Pacts', () => const GuardView(), color: Hes.red),
        tile(Icons.alarm, 'Alarms', alarms == 0 ? 'Wake quests that ring through Do Not Disturb' : '$alarms active', () => const AlarmsView(), color: Hes.sys),
        tile(Icons.storefront_outlined, 'System Shop', '${hes.state.coins} coins', () => const ShopView(), f: HesFeature.shop, color: Hes.gold),
        tile(Icons.auto_graph, 'Skills', '${hes.state.skills.length} learned · rust after 21 days', () => const SkillsView(), f: HesFeature.skills, color: Hes.green),
        tile(Icons.history, 'Log', 'Everything the System recorded', () => const LogView(), f: HesFeature.analytics),

        const SysHeader('Phone, automation & security', color: Hes.red),
        tile(Icons.bolt, 'Auto mode', AutoMode(hes.state.ext).killed ? 'KILL SWITCH ON · everything asks first' : '${AutoMode.kinds.where(AutoMode(hes.state.ext).isOn).length} of ${AutoMode.kinds.length} on · send, comment, like, post, tools', () => const AutoModeView(),
            color: AutoMode(hes.state.ext).killed ? Hes.red : Hes.gold),
        tile(Icons.notifications_active_outlined, 'Reminders & popups', 'Shown over any app, even when HES is closed · harder to dismiss each time you ignore them', () => const PopupsView(), color: Hes.gold),
        tile(Icons.mark_chat_unread_outlined, 'Messages & auto-reply', 'Notification feed · HES answers WhatsApp for you', () => const AutoReplyView()),
        tile(Icons.phone_disabled_outlined, 'Unwanted calls', 'Hidden numbers and numbers you do not know', () => const CallsView(), color: Hes.red),
        tile(Icons.devices_other, 'Devices', 'Share phone to phone · TV · earbuds · laptop', () => const HesDevicesView(), color: Hes.blue),
        tile(Icons.place_outlined, 'Places', 'Your places, trips, rooms, and what is around you', () => const PlacesView(), color: Hes.green),
        tile(Icons.sensors, 'Senses', 'Steps, motion, compass, light, battery, signal, location', () => const SensesView(), color: Hes.green),
        tile(Icons.key_outlined, 'Vault', 'Passwords, cards and codes · your fingerprint or PIN opens it, the AI never sees it', () => const VaultView(), color: Hes.gold),
        tile(Icons.lock_outline, 'Security', 'App locks, seals, anti-theft · confidence ${hes.ownerConfidence.value}/100', () => const SecurityView(), color: hes.ownerConfidence.value < 70 ? Hes.red : Hes.sysSoft),
        tile(Icons.home_outlined, 'Home screen', 'Make HES your phone\'s home, with every app in the drawer', () => const LauncherSettingsView(), f: HesFeature.launcher),

        const SysHeader('Device & settings'),
        tile(Icons.verified_user_outlined, 'Permissions', 'Phone Control, usage, overlays, notifications, mic, Bluetooth, location', () => const PermissionsView()),
        tile(Icons.system_update, 'Updates & backup', hes.update.value == null ? 'Install new builds in place · back up your System' : 'HES ${hes.update.value!.label} is ready', () => const UpdatesView(),
            color: hes.update.value == null ? Hes.sysSoft : Hes.gold),
        tile(Icons.tune, 'Settings', 'Profile, paths, persona, targets, Fog of War', () => const SettingsView()),
      ]);
    });
  }
}

// ── Alarms ──────────────────────────────────────────────────────────────────

class AlarmsView extends StatelessWidget {
  const AlarmsView({super.key});
  static const _days = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return HesPage(
      title: 'Alarms',
      subtitle: 'WAKE QUEST: RISE WITHIN 5 MIN FOR THE REWARD',
      fab: FloatingActionButton.small(
        backgroundColor: Hes.sys,
        child: const Icon(Icons.add, color: Colors.black),
        onPressed: () async {
          final t = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 7, minute: 0));
          if (t == null) return;
          hes.e.addAlarm(t.hour, t.minute, label: 'Wake up');
          hes.changed();
          await hes.scheduleAlarms();
          if (!await HesNative.canExactAlarm()) {
            Hes.toast('Allow "Alarms & reminders" for HES so it rings on time.');
            await HesNative.openExactAlarmSettings();
          }
        },
      ),
      body: Obx(() {
        hes.rev.value;
        final list = hes.state.alarms;
        return ListView(padding: const EdgeInsets.all(14), children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SysPanel(
              accent: Hes.gold,
              onTap: () => Get.to(() => const WakeScanView())?.then((_) => hes.rev.value++),
              child: Row(children: [
                const Icon(Icons.qr_code_scanner, color: Hes.gold, size: 20),
                const SizedBox(width: 10),
                Expanded(child: Text(WakeScan(hes.state.ext).on ? 'Scan to stop is ON: the wake alarm stops at your code' : 'Scan to stop: a code in the bathroom turns the wake alarm off', style: AssimilisBrand.body(13))),
              ]),
            ),
          ),
          if (list.isEmpty) const HudNote('No alarms. Tap + or tell the Core "wake me at 6:30 on weekdays".'),
          for (final a in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SysPanel(
                accent: a.enabled ? Hes.sys : AssimilisBrand.faint,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Text(a.timeLabel, style: AssimilisBrand.display(30, color: a.enabled ? AssimilisBrand.text : AssimilisBrand.faint)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(a.label, style: AssimilisBrand.label(11)),
                        InkWell(
                          onTap: () async {
                            a.wakeQuest = !a.wakeQuest;
                            hes.changed();
                            await hes.scheduleAlarms();
                          },
                          child: Text(a.wakeQuest ? 'Wake up alarm · tap to make it a reminder' : 'Reminder · tap to make it a wake up alarm', style: AssimilisBrand.label(9, color: a.wakeQuest ? Hes.gold : AssimilisBrand.muted)),
                        ),
                      ]),
                    ),
                    Switch(
                      value: a.enabled,
                      onChanged: (v) async {
                        a.enabled = v;
                        hes.changed();
                        await hes.scheduleAlarms();
                      },
                    ),
                  ]),
                  Row(children: [
                    for (var d = 1; d <= 7; d++)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: InkWell(
                          onTap: () async {
                            a.weekdays.contains(d) ? a.weekdays.remove(d) : a.weekdays.add(d);
                            hes.changed();
                            await hes.scheduleAlarms();
                          },
                          child: Container(
                            width: 30,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              border: Border.all(color: a.weekdays.contains(d) ? Hes.sys : AssimilisBrand.line),
                              color: a.weekdays.contains(d) ? Hes.sys.withValues(alpha: 0.15) : null,
                            ),
                            child: Text(_days[d - 1], style: AssimilisBrand.label(11, color: a.weekdays.contains(d) ? Hes.sysSoft : AssimilisBrand.faint)),
                          ),
                        ),
                      ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, color: AssimilisBrand.faint),
                      onPressed: () async {
                        await HesNative.cancelAlarm(a.id);
                        hes.state.alarms.remove(a);
                        hes.changed();
                      },
                    ),
                  ]),
                  Text(a.weekdays.isEmpty ? 'Once' : 'Repeats', style: AssimilisBrand.label(9)),
                ]),
              ),
            ),
        ]);
      }),
    );
  }
}

// ── Sync ────────────────────────────────────────────────────────────────────

class SyncView extends StatefulWidget {
  const SyncView({super.key});
  @override
  State<SyncView> createState() => _SyncViewState();
}

class _SyncViewState extends State<SyncView> {
  bool _paired = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    HermesLink.instance.configured.then((v) => mounted ? setState(() => _paired = v) : null);
  }

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    final st = hes.state.settings;
    return HesPage(
      title: 'Sync',
      subtitle: 'A DATED FOLDER FOR YOUR ASSIMILIS',
      body: Obx(() {
        hes.rev.value;
        final last = hes.state.lastSnapshotAt;
        return ListView(padding: const EdgeInsets.all(14), children: [
          Text(
            'Every few hours HES writes a folder (HES/yyyy-MM-dd_HHmm) with a journal, stats, quests, meals, screen time and events, '
            'keeps a copy on the phone, and sends it to your Assimilis workspace. If Assimilis is offline it waits and sends later. '
            'Progress photos and the Privacy Vault never leave the phone.',
            style: AssimilisBrand.label(10),
          ),
          const SizedBox(height: 12),
          SysPanel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(_paired ? 'Assimilis paired.' : 'Assimilis not paired: folders stay on the phone.', style: AssimilisBrand.body(13)),
              if (!_paired) TextButton(onPressed: () => Get.to(() => const BrainView()), child: const Text('PAIR IN BRAIN')),
              Text(last == 0 ? 'No snapshot yet.' : 'Last snapshot: ${DateTime.fromMillisecondsSinceEpoch(last).toString().substring(0, 16)}', style: AssimilisBrand.label(10)),
              const SizedBox(height: 10),
              Text('SEND EVERY', style: AssimilisBrand.label(10)),
              Wrap(spacing: 6, children: [
                for (final h in [0, 4, 8, 12, 24])
                  ChoiceChip(
                    label: Text(h == 0 ? 'MANUAL' : '${h}H'),
                    selected: st.syncEveryHours == h,
                    onSelected: (_) {
                      st.syncEveryHours = h;
                      hes.changed();
                    },
                  ),
              ]),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Include meal photos'),
                subtitle: Text('Off by default', style: AssimilisBrand.label(9)),
                value: st.shareMealPhotos,
                onChanged: (v) {
                  st.shareMealPhotos = v;
                  hes.changed();
                },
              ),
              const SizedBox(height: 6),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        final r = await hes.syncNow();
                        if (mounted) setState(() => _busy = false);
                        Hes.toast(r);
                      },
                child: Text(_busy ? 'SENDING…' : 'SEND NOW'),
              ),
              const SizedBox(height: 6),
              OutlinedButton(
                onPressed: () async {
                  final f = await hes.exportZip();
                  await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], text: 'HES export'));
                },
                child: const Text('EXPORT ZIP'),
              ),
              const SizedBox(height: 8),
              Text(hes.syncStatus.value, style: AssimilisBrand.label(10, color: Hes.sysSoft)),
            ]),
          ),
        ]);
      }),
    );
  }
}

// ── Shop ────────────────────────────────────────────────────────────────────

class ShopView extends StatelessWidget {
  const ShopView({super.key});
  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return HesPage(
      title: 'System Shop',
      body: Obx(() {
        hes.rev.value;
        return ListView(padding: const EdgeInsets.all(14), children: [
          Text('${hes.state.coins} COINS', style: AssimilisBrand.display(22, color: Hes.gold)),
          const SizedBox(height: 4),
          Text('Coins come from quests. Spend them on rewards you would have taken anyway, guilt-free.', style: AssimilisBrand.label(10)),
          const SizedBox(height: 12),
          for (final it in hes.state.shop)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SysPanel(
                accent: Hes.gold,
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(it.name, style: AssimilisBrand.body(14, w: FontWeight.w600)),
                      Text(it.description, style: AssimilisBrand.label(9)),
                      if (it.redeemed > 0) Text('Redeemed ×${it.redeemed}', style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
                    ]),
                  ),
                  FilledButton(
                    onPressed: it.id == 'shop-pass'
                        ? () => Get.to(() => const GuardView())
                        : () {
                            final err = hes.e.redeem(it.id);
                            Hes.toast(err ?? 'Redeemed: ${it.name}. Enjoy it.');
                            hes.changed();
                          },
                    child: Text('${it.cost}'),
                  ),
                ]),
              ),
            ),
          TextButton.icon(
            onPressed: () {
              final name = TextEditingController();
              final cost = TextEditingController(text: '100');
              Get.dialog(Theme(
                data: Hes.theme(),
                child: AlertDialog(
                  title: const Text('New reward'),
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    TextField(controller: name, decoration: const InputDecoration(labelText: 'Reward')),
                    const SizedBox(height: 8),
                    TextField(controller: cost, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Cost (coins)')),
                  ]),
                  actions: [
                    TextButton(onPressed: Get.back, child: const Text('CANCEL')),
                    FilledButton(
                      onPressed: () {
                        if (name.text.trim().isEmpty) return;
                        hes.state.shop.add(ShopItem(id: 'shop-${DateTime.now().millisecondsSinceEpoch}', name: name.text.trim(), cost: int.tryParse(cost.text) ?? 100, description: 'Custom reward'));
                        hes.changed();
                        Get.back();
                      },
                      child: const Text('ADD'),
                    ),
                  ],
                ),
              ));
            },
            icon: const Icon(Icons.add),
            label: const Text('ADD REWARD'),
          ),
        ]);
      }),
    );
  }
}

// ── Skills ──────────────────────────────────────────────────────────────────

class SkillsView extends StatelessWidget {
  const SkillsView({super.key});
  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return HesPage(
      title: 'Skills',
      fab: FloatingActionButton.small(
        backgroundColor: Hes.sys,
        child: const Icon(Icons.add, color: Colors.black),
        onPressed: () {
          final name = TextEditingController();
          var stat = StatId.INT;
          Get.dialog(Theme(
            data: Hes.theme(),
            child: StatefulBuilder(
              builder: (_, set) => AlertDialog(
                title: const Text('Learn a skill'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Skill (e.g. Spanish, Sales calls)')),
                  const SizedBox(height: 8),
                  Wrap(spacing: 4, children: [for (final s in StatId.values) ChoiceChip(label: Text(s.name), selected: s == stat, onSelected: (_) => set(() => stat = s))]),
                ]),
                actions: [
                  TextButton(onPressed: Get.back, child: const Text('CANCEL')),
                  FilledButton(
                    onPressed: () {
                      if (name.text.trim().isEmpty) return;
                      hes.e.addSkill(name.text.trim(), stat);
                      hes.changed();
                      Get.back();
                    },
                    child: const Text('LEARN'),
                  ),
                ],
              ),
            ),
          ));
        },
      ),
      body: Obx(() {
        hes.rev.value;
        final e = hes.e;
        if (hes.state.skills.isEmpty) return const HudNote('No skills yet. Skills you stop practising for 21 days turn RUSTY.');
        return ListView(padding: const EdgeInsets.all(14), children: [
          for (final k in hes.state.skills)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SysPanel(
                accent: e.isRusty(k) ? Hes.red : Hes.statColor(k.stat),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${k.name}  LV ${k.level}', style: AssimilisBrand.body(14, w: FontWeight.w600)),
                      Text(e.isRusty(k) ? 'RUSTY: practise to restore' : '${k.stat.name} · last practised ${DateTime.fromMillisecondsSinceEpoch(k.lastPracticedAt).toString().substring(0, 10)}',
                          style: AssimilisBrand.label(9, color: e.isRusty(k) ? Hes.red : AssimilisBrand.muted)),
                    ]),
                  ),
                  FilledButton(
                    onPressed: () {
                      hes.announce(hes.e.practiceSkill(k.id));
                      hes.changed();
                    },
                    child: const Text('PRACTISED'),
                  ),
                ]),
              ),
            ),
        ]);
      }),
    );
  }
}

// ── Log ─────────────────────────────────────────────────────────────────────

class LogView extends StatelessWidget {
  const LogView({super.key});
  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    final ev = hes.state.events.take(300).toList();
    return HesPage(
      title: 'Log',
      body: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: ev.length,
        itemBuilder: (_, i) {
          final x = ev[i];
          final t = DateTime.fromMillisecondsSinceEpoch(x.at);
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 86, child: Text('${t.month}/${t.day} ${hm(t.hour, t.minute)}', style: AssimilisBrand.label(9))),
              SizedBox(width: 58, child: Text(x.kind.toUpperCase(), style: AssimilisBrand.label(9, color: Hes.sysSoft))),
              Expanded(child: Text(x.summary, style: AssimilisBrand.body(12))),
              if (x.xp != 0) Text(' +${x.xp}', style: AssimilisBrand.label(9, color: Hes.green)),
            ]),
          );
        },
      ),
    );
  }
}

// ── Permissions ─────────────────────────────────────────────────────────────

class PermissionsView extends StatefulWidget {
  const PermissionsView({super.key});
  @override
  State<PermissionsView> createState() => _PermissionsViewState();
}

class _PermissionsViewState extends State<PermissionsView> with WidgetsBindingObserver {
  final _ok = <String, bool>{};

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
    final m = {
      'acc': await HesNative.accessibilityOn(),
      'usage': await HesNative.usageAccessOn(),
      'alarm': await HesNative.canExactAlarm(),
      'cal': await Permission.calendarFullAccess.isGranted,
      'notif': await Permission.notification.isGranted,
      'mic': await Permission.microphone.isGranted,
      'battery': await Permission.ignoreBatteryOptimizations.isGranted,
      'nl': await HesNative.notificationAccessOn(),
      'contacts': await Permission.contacts.isGranted,
      'sms': await Permission.sms.isGranted,
      'loc': await Permission.locationWhenInUse.isGranted,
      'act': await Permission.activityRecognition.isGranted,
      'admin': await HesNative.adminOn(),
    };
    if (mounted) setState(() => _ok.addAll(m));
  }

  @override
  Widget build(BuildContext context) {
    Widget row(String k, String title, String why, Future<void> Function() fix) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SysPanel(
            accent: _ok[k] == true ? Hes.green : Hes.red,
            child: Row(children: [
              Icon(_ok[k] == true ? Icons.check_circle : Icons.error_outline, color: _ok[k] == true ? Hes.green : Hes.red, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: AssimilisBrand.body(14, w: FontWeight.w600)),
                  Text(why, style: AssimilisBrand.label(9)),
                ]),
              ),
              if (_ok[k] != true) TextButton(onPressed: () async => fix(), child: const Text('ALLOW')),
            ]),
          ),
        );
    return HesPage(
      title: 'Permissions',
      body: ListView(padding: const EdgeInsets.all(14), children: [
        row('acc', 'Phone Control', 'Accessibility: warn, close apps, do phone tasks for you', HesNative.openAccessibilitySettings),
        row('usage', 'Usage Access', 'Count screen time per app', HesNative.openUsageAccessSettings),
        row('alarm', 'Alarms & reminders', 'Alarms ring exactly on time', HesNative.openExactAlarmSettings),
        row('notif', 'Notifications', 'Alarms and System notices', () async => Permission.notification.request()),
        row('cal', 'Calendar', 'Read your day and add dungeons', () async => Permission.calendarFullAccess.request()),
        row('mic', 'Microphone', 'Talk to the Core', () async => Permission.microphone.request()),
        row('battery', 'No battery limits', 'Keeps the shield and alarms alive in the background', HesNative.openBatterySettings),
        row('nl', 'Notification Access', 'Message feed, WhatsApp auto-reply, theft commands', HesNative.openNotificationAccess),
        row('contacts', 'Contacts', 'Text people by name ("text Mom…")', () async => Permission.contacts.request()),
        row('sms', 'SMS', 'Send texts straight away', () async => Permission.sms.request()),
        row('loc', 'Location', 'Where you are, speed, and Find-my-phone', () async => Permission.locationWhenInUse.request()),
        row('act', 'Physical activity', 'Count your steps', () async => Permission.activityRecognition.request()),
        row('admin', 'Instant lock', 'Lock the screen at once and spot failed unlocks', HesNative.requestAdmin),
        const SizedBox(height: 8),
        Text('HES is sideloaded, so Android may hide "Phone Control" at first. If it is greyed out: Settings → Apps → HES → ⋮ → Allow restricted settings, then try again.',
            style: AssimilisBrand.label(9)),
      ]),
    );
  }
}

// ── Settings ────────────────────────────────────────────────────────────────

class SettingsView extends StatelessWidget {
  const SettingsView({super.key});
  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return HesPage(
      title: 'Settings',
      body: Obx(() {
        hes.rev.value;
        final s = hes.state;
        final st = s.settings;
        return ListView(padding: const EdgeInsets.all(14), children: [
          ListTile(
            leading: const Icon(Icons.badge_outlined),
            title: Text(s.profile.name),
            subtitle: Text('${s.profile.mainClass}${s.profile.aim.isEmpty ? '' : ' (aim: ${s.profile.aim})'} · ${s.profile.paths.map((p) => p.label).join(', ')}', style: AssimilisBrand.label(9)),
            trailing: const Icon(Icons.edit, size: 18),
            onTap: () => Get.to(() => const OnboardingView(editing: true)),
          ),
          if (s.profile.titles.isNotEmpty) ...[
            const SysHeader('Title'),
            Wrap(spacing: 6, children: [
              for (final t in s.profile.titles)
                ChoiceChip(
                  label: Text(t),
                  selected: s.profile.activeTitle == t,
                  onSelected: (_) {
                    s.profile.activeTitle = t;
                    s.profile.titlePinned = true;
                    hes.changed();
                  },
                ),
            ]),
          ],
          const SysHeader('Voice'),
          SwitchListTile(
            title: const Text('System speaks'),
            value: st.voiceOn,
            onChanged: (v) {
              st.voiceOn = v;
              hes.changed();
            },
          ),
          Wrap(spacing: 6, children: [
            for (final p in VoicePersona.values)
              ChoiceChip(
                label: Text(switch (p) { VoicePersona.solo => 'SYSTEM (COLD)', VoicePersona.constellation => 'CONSTELLATION', VoicePersona.jarvis => 'JARVIS' }),
                selected: st.persona == p,
                onSelected: (_) {
                  st.persona = p;
                  hes.changed();
                  hes.pushGuard();
                },
              ),
          ]),
          const SysHeader('Targets'),
          _Num('Calories / day', st.caloriesTarget, (v) => st.caloriesTarget = v),
          _Num('Protein (g) / day', st.proteinTarget, (v) => st.proteinTarget = v),
          _Num('Evening debrief hour (0–23)', st.nightlyBriefHour, (v) => st.nightlyBriefHour = v.clamp(0, 23)),
          const SysHeader('System'),
          SwitchListTile(
            title: const Text('Fog of War'),
            subtitle: Text('Unlock the Shop, Skills, Addons and Log as your streak grows', style: AssimilisBrand.label(9)),
            value: st.fogOfWar,
            onChanged: (v) {
              st.fogOfWar = v;
              hes.changed();
            },
          ),
          if (s.facts.isNotEmpty) ...[
            const SysHeader('What the System remembers'),
            for (final f in s.facts.toList())
              ListTile(
                dense: true,
                title: Text(f, style: AssimilisBrand.body(13)),
                trailing: IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () {
                    s.facts.remove(f);
                    hes.changed();
                  },
                ),
              ),
          ],
        ]);
      }),
    );
  }
}

class _Num extends StatelessWidget {
  final String label;
  final int value;
  final void Function(int) set;
  const _Num(this.label, this.value, this.set);
  @override
  Widget build(BuildContext context) => ListTile(
        title: Text(label),
        trailing: Text('$value', style: AssimilisBrand.display(14, color: Hes.sysSoft)),
        onTap: () {
          final c = TextEditingController(text: '$value');
          Get.dialog(Theme(
            data: Hes.theme(),
            child: AlertDialog(
              title: Text(label),
              content: TextField(controller: c, autofocus: true, keyboardType: TextInputType.number),
              actions: [
                FilledButton(
                  onPressed: () {
                    final v = int.tryParse(c.text.trim());
                    if (v != null) {
                      set(v);
                      HesController.to.changed();
                    }
                    Get.back();
                  },
                  child: const Text('SAVE'),
                ),
              ],
            ),
          ));
        },
      );
}

// ── Updates & backup ────────────────────────────────────────────────────────

/// New builds install over the old one (no uninstall, nothing lost), and a backup file covers the rare case
/// Android cannot update in place.
class UpdatesView extends StatefulWidget {
  const UpdatesView({super.key});
  @override
  State<UpdatesView> createState() => _UpdatesViewState();
}

class _UpdatesViewState extends State<UpdatesView> with WidgetsBindingObserver {
  String _version = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HesUpdater.installedVersion().then((v) => mounted ? setState(() => _version = v) : null).catchError((_) {});
    final hes = HesController.to;
    if (hes.update.value == null) hes.checkUpdate(force: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // Back from "Install unknown apps": carry on with the install.
    final hes = HesController.to;
    if (s == AppLifecycleState.resumed && hes.updateStep.value == UpdateStep.needsPermission) {
      HesUpdater.canInstall().then((ok) => ok ? hes.retryInstall() : null);
    }
  }

  Future<void> _restore() async {
    final hes = HesController.to;
    final picked = await FilePicker.pickFiles(type: FileType.any);
    if (picked.isEmpty) return;
    final f = picked.single;
    List<int>? bytes;
    try {
      bytes = await f.readAsBytes();
    } catch (_) {
      bytes = f.path == null ? null : await File(f.path!).readAsBytes();
    }
    if (bytes == null) return Hes.toast('Could not read that file.');
    try {
      final back = HesController.parseBackup(utf8.decode(bytes, allowMalformed: true));
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Restore this backup?'),
          content: Text('${back.profile.name} · ${back.addons.length} addons · ${back.quests.length} quests.\nIt replaces everything HES has now (a copy of the current state is kept on the phone).'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('CANCEL')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('RESTORE')),
          ],
        ),
      );
      if (ok == true) Hes.toast(await hes.restore(utf8.decode(bytes, allowMalformed: true)));
    } on FormatException catch (err) {
      Hes.toast(err.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return HesPage(
      title: 'Updates',
      subtitle: 'INSTALL IN PLACE · NOTHING LOST',
      body: Obx(() {
        hes.rev.value;
        final r = hes.update.value;
        final step = hes.updateStep.value;
        final busy = step == UpdateStep.checking || step == UpdateStep.downloading || step == UpdateStep.installing;
        return ListView(padding: const EdgeInsets.all(14), children: [
          SysPanel(
            accent: r == null ? Hes.sys : Hes.gold,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(r == null ? 'INSTALLED' : 'UPDATE AVAILABLE', style: AssimilisBrand.label(11, color: r == null ? Hes.sysSoft : Hes.gold)),
              const SizedBox(height: 4),
              Text(r == null ? 'HES $_version' : 'HES ${r.label}', style: AssimilisBrand.body(16)),
              if (r != null) Text('You have $_version${r.at == null ? '' : ' · published ${r.at!.toLocal().toString().substring(0, 16)}'}', style: AssimilisBrand.label(9)),
              if (step == UpdateStep.downloading) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(value: hes.updateProgress.value > 0 ? hes.updateProgress.value : null),
              ],
              if (hes.updateStatus.value.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(hes.updateStatus.value, style: AssimilisBrand.label(10, color: step == UpdateStep.failed || step == UpdateStep.newKey ? Hes.red : Hes.sysSoft)),
              ],
              const SizedBox(height: 10),
              if (r != null)
                FilledButton.icon(
                  icon: const Icon(Icons.system_update),
                  onPressed: busy ? null : (step == UpdateStep.needsPermission ? hes.retryInstall : hes.installUpdate),
                  label: Text(switch (step) {
                    UpdateStep.downloading => 'DOWNLOADING ${(hes.updateProgress.value * 100).round()}%',
                    UpdateStep.installing => 'OPENING INSTALLER…',
                    UpdateStep.needsPermission => 'INSTALL',
                    _ => 'UPDATE NOW',
                  }),
                ),
              OutlinedButton(
                onPressed: busy ? null : () => hes.checkUpdate(force: true),
                child: Text(step == UpdateStep.checking ? 'CHECKING…' : 'CHECK NOW'),
              ),
            ]),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Check every day'),
            subtitle: Text('A [SYSTEM] notice when a new build is out', style: AssimilisBrand.label(9)),
            value: hes.state.settings.autoUpdate,
            onChanged: (v) {
              hes.state.settings.autoUpdate = v;
              hes.changed();
            },
          ),
          const SysHeader('Backup'),
          Text(
            'Everything HES knows about you (level, stats, quests, addons, settings) in one file. Before every update a copy goes to '
            'Downloads automatically. Use RESTORE after a reinstall or on a new phone.',
            style: AssimilisBrand.label(10),
          ),
          const SizedBox(height: 8),
          FilledButton.tonal(onPressed: () async => Hes.toast(await hes.backupToDownloads()), child: const Text('BACKUP TO DOWNLOADS')),
          OutlinedButton(
            onPressed: () async {
              final f = await hes.backupFile();
              await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], text: 'HES backup'));
            },
            child: const Text('SHARE BACKUP (DRIVE, EMAIL…)'),
          ),
          OutlinedButton(onPressed: _restore, child: const Text('RESTORE FROM FILE')),
        ]);
      }),
    );
  }
}

/// Shared infrastructure promoted directly into HES (retiring the 3 separate Shadow Army chat UIs).
class ComputeHubView extends StatelessWidget {
  const ComputeHubView({super.key});

  Widget _item(IconData icon, String title, String sub, Color color, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: SysPanel(
          accent: color,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          onTap: onTap,
          child: Row(children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title.toUpperCase(), style: AssimilisBrand.label(11, color: AssimilisBrand.text, w: FontWeight.w700)),
                Text(sub, style: AssimilisBrand.label(9, color: AssimilisBrand.muted)),
              ]),
            ),
            const Icon(Icons.chevron_right, color: AssimilisBrand.faint, size: 18),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return HesPage(
      title: 'Compute, MCP & Media',
      subtitle: 'UNIFIED CORE INFRASTRUCTURE · ZERO SEPARATE CHAT APPS',
      body: ListView(padding: const EdgeInsets.all(14), children: [
        Text(
          'All local AI models, external MCP servers, image generation, A2A discovery, and phone automation now run directly inside HES Core.',
          style: AssimilisBrand.label(10, color: AssimilisBrand.faint),
        ),
        const SizedBox(height: 10),
        _item(
          Icons.extension_rounded,
          'MCP Servers & Marketplace',
          'Connect external Streamable HTTP & SSE MCP servers so Core can invoke their tools',
          Hes.sys,
          () => Get.to(() => Theme(data: AppTheme.dark(), child: const McpSettingsScreen())),
        ),
        _item(
          Icons.photo_library_outlined,
          'AI Image Gallery',
          'Browse, save, and share images generated by Core, Stable Diffusion, or offline forge',
          Hes.gold,
          () => Get.to(() => Theme(data: AppTheme.dark(), child: const GalleryScreen())),
        ),
        _item(
          Icons.download_for_offline_outlined,
          'Local Models & Library',
          'Manage downloaded GGUF language models and on-device Stable Diffusion weights',
          Hes.green,
          () => Get.to(() => Theme(data: AssimilisBrand.theme(), child: const ModelView())),
        ),
        _item(
          Icons.radar_rounded,
          'A2A Nearby & Mesh',
          'Discover nearby Assimilis / HES devices over LAN mDNS with multicast lock',
          Hes.purple,
          () => Get.to(() => Theme(data: AssimilisBrand.theme(), child: const DevicesView())),
        ),
        _item(
          Icons.hub_rounded,
          'RAM Cluster Pooling',
          'Pool RAM across nearby devices to run larger offline models together',
          Hes.sysSoft,
          () => Get.to(() => Theme(data: AssimilisBrand.theme(), child: const ClusterView())),
        ),
        _item(
          Icons.dns_outlined,
          'LAN OpenAI API Server',
          'Expose this phone\'s loaded local model on your Wi-Fi / Tailscale network',
          Hes.green,
          () => Get.to(() => Theme(data: AssimilisBrand.theme(), child: const ServerView())),
        ),
      ]),
    );
  }
}

