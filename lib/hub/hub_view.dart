import '../hes/tools/termux_cli.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

import '../assimilis/a2a/a2a.dart';
import '../assimilis/a2a/devices_view.dart';
import '../assimilis/links/hermes_link.dart';
import '../assimilis/links/links_view.dart';
import '../controllers/settings_controller.dart';
import '../core/routes.dart';
import '../phone_agent/private_agent_main.dart' show PrivateAgentApp;
import '../views/cluster_view.dart';
import '../views/server_view.dart';
import '../workstation/pocketstrike_main.dart' show PocketStrikeApp;
import 'brand.dart';
import 'hud.dart';
import 'permissions_view.dart';
import 'shadow_brain.dart';

/// Whether the Phone Agent's own onboarding is finished (set in main.dart).
bool phoneAgentOnboarded = false;

/// 3MA — 3 Mobile Agents: PrivateLM, PocketStrike, and PrivateAgent
/// unified around a shared GGUF/cloud model library, RAM cluster pooling,
/// local OpenAI API server, and Assimilis/A2A agent networking.
class HubView extends StatefulWidget {
  const HubView({super.key});
  @override
  State<HubView> createState() => _HubViewState();
}

class _HubViewState extends State<HubView> {
  int _localModels = 0;
  bool _assimilisLinked = false;

  @override
  void initState() {
    super.initState();
    _refreshStatus();
  }

  /// Flip an agent between "Same as HES core" and its own model. PrivateLM's own source is its inference mode.
  Future<void> _setSource(ShadowAgent a, ShadowSource s) async {
    if (a.id == ShadowBrain.privateLM.id && Get.isRegistered<SettingsController>()) {
      await Get.find<SettingsController>().setInferenceMode(switch (s) { ShadowSource.core => 'core', ShadowSource.cli => 'cli', _ => 'local' });
    } else {
      await ShadowBrain.setSource(a.id, s);
    }
    if (mounted) setState(() {});
  }

  Widget _sourcePicker(ShadowAgent a, Color accent) {
    final src = ShadowBrain.sourceOf(a.id);
    Widget chip(String label, ShadowSource s, bool on, {VoidCallback? tap, String? key}) => GestureDetector(
          key: ValueKey(key ?? 'src_${a.id}_${s.name}'),
          onTap: tap ?? () => _setSource(a, s),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: on ? accent.withValues(alpha: 0.22) : Colors.transparent,
              border: Border.all(color: on ? accent : AssimilisBrand.faint),
            ),
            child: Text(label, style: AssimilisBrand.label(9, color: on ? AssimilisBrand.text : AssimilisBrand.muted)),
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('BRAIN', style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
        chip('SAME AS HES CORE', ShadowSource.core, src == ShadowSource.core),
        chip('OWN MODEL', ShadowSource.own, src == ShadowSource.own),
        chip('CLI (TERMUX)', ShadowSource.cli, src == ShadowSource.cli),
        if (src == ShadowSource.cli)
          for (final c in TermuxCli.clis.keys)
            chip(c.toUpperCase(), ShadowSource.cli, ShadowBrain.cliOf(a.id) == c, key: 'cli_${a.id}_$c', tap: () async {
              await ShadowBrain.setCli(a.id, c);
              if (mounted) setState(() {});
            }),
      ]),
    );
  }

  Widget _delegations() {
    final log = ShadowBrain.log.take(8).toList();
    return HudPanel(
      padding: const EdgeInsets.all(12),
      accent: AssimilisBrand.violetSoft,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Best at: ${ShadowBrain.agents.map((a) => '${a.name}: ${a.best}').join(' · ')}',
            style: AssimilisBrand.body(11, color: AssimilisBrand.muted)),
        const SizedBox(height: 8),
        if (log.isEmpty)
          Text('No hand-offs yet. Say "ask PocketStrike to …" or let HES pick.',
              style: AssimilisBrand.body(12, color: AssimilisBrand.muted))
        else
          for (final e in log)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                '${e['ok'] == true ? '✓' : '✗'} ${e['from']} → ${e['to']}: ${e['task']}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AssimilisBrand.body(12),
              ),
            ),
      ]),
    );
  }

  Future<void> _refreshStatus() async {
    try {
      final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/models');
      final count = dir.existsSync()
          ? dir
              .listSync()
              .where((f) => RegExp(r'\.(gguf|litertlm|safetensors)$').hasMatch(f.path))
              .length
          : 0;
      final linked = await HermesLink.instance.configured;
      if (mounted) {
        setState(() {
          _localModels = count;
          _assimilisLinked = linked;
        });
      }
    } catch (_) {}
  }

  Future<void> _go(Widget w) async {
    await Get.to(() => Theme(data: AssimilisBrand.theme(), child: w));
    await _refreshStatus();
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: AssimilisBrand.theme(),
      child: Scaffold(
        backgroundColor: AssimilisBrand.graphite,
        body: Stack(children: [
          const Positioned.fill(child: CustomPaint(painter: GridBackdrop())),
          SafeArea(
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 36), children: [
              // Clean professional 3MA Header
              HudPanel(
                padding: const EdgeInsets.all(16),
                accent: AssimilisBrand.violet,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AssimilisBrand.violet.withValues(alpha: 0.16),
                        border: Border.all(color: AssimilisBrand.violet, width: 1.5),
                      ),
                      child: Text('3MA', style: AssimilisBrand.display(13, color: AssimilisBrand.violetSoft, w: FontWeight.w800)),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('3 MOBILE AGENTS',
                            style: AssimilisBrand.display(18, color: AssimilisBrand.text, w: FontWeight.w800)),
                        const SizedBox(height: 2),
                        Text('SHARED MODELS · A2A NETWORK · ASSIMILIS LINK',
                            style: AssimilisBrand.label(10, color: AssimilisBrand.violetSoft)),
                      ]),
                    ),
                  ]),
                  const SizedBox(height: 14),
                  Obx(() {
                    final peers = A2a.instance.peers.length;
                    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      HudStat('Shared Models', '$_localModels', color: AssimilisBrand.mint),
                      HudStat('A2A Peers', '$peers', color: AssimilisBrand.violetSoft),
                      HudStat('Assimilis Link', _assimilisLinked ? 'READY' : 'LOCAL',
                          color: _assimilisLinked ? AssimilisBrand.mint : AssimilisBrand.muted),
                    ]);
                  }),
                ]),
              ),

              const HudHeader('3 Mobile Agents'),
              _agentCard(
                icon: Icons.chat_bubble_outline_rounded,
                badge: 'AGENT 01',
                title: 'PrivateLM — Local Models & Chat',
                sub: 'Run on-device GGUF LLMs, image gen, and manage the shared model library.',
                accent: AssimilisBrand.violet,
                agent: ShadowBrain.privateLM,
                onTap: () async {
                  await Get.toNamed(AppRoutes.home);
                  await _refreshStatus();
                },
              ),
              _agentCard(
                icon: Icons.hub_outlined,
                badge: 'AGENT 02',
                title: 'PocketStrike — AI Workstation',
                sub: 'Multi-step ReAct agent, MCP tool servers, cloud + shared local & Assimilis models.',
                accent: const Color(0xFF26C6DA),
                agent: ShadowBrain.pocketStrike,
                onTap: () => _go(const PocketStrikeApp()),
              ),
              _agentCard(
                icon: Icons.phone_android_rounded,
                badge: 'AGENT 03',
                title: 'PrivateAgent — Phone Automation',
                sub: 'Autonomous Android screen control via Accessibility Service & skill memory.',
                accent: AssimilisBrand.magenta,
                agent: ShadowBrain.privateAgent,
                // With "Same as HES core" there is nothing to set up: skip its API-key onboarding.
                onTap: () => _go(PrivateAgentApp(
                    onboardingCompleted: phoneAgentOnboarded || ShadowBrain.usesCore(ShadowBrain.privateAgent.id))),
              ),

              const HudHeader('Hand-offs'),
              _delegations(),

              const HudHeader('Model Sharing & Agent Network'),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.45,
                children: [
                  _tile(Icons.link_rounded, 'Models & Links', 'Assimilis V2 · keys · library', AssimilisBrand.green,
                      const LinksView()),
                  _tile(Icons.device_hub_rounded, 'A2A Agents', 'Connect Assimilis & peers', AssimilisBrand.violetSoft,
                      const DevicesView()),
                  _tile(Icons.memory_rounded, 'RAM Cluster', 'Pool phones & PCs', const Color(0xFF26C6DA),
                      const ClusterView()),
                  _tile(Icons.dns_rounded, 'OpenAI Server', 'Share local model on LAN', AssimilisBrand.magenta,
                      const ServerView()),
                ],
              ),

              const HudHeader('Permissions'),
              _agentCard(
                icon: Icons.verified_user_outlined,
                badge: 'SYSTEM',
                title: 'Safety & Android Permissions',
                sub: 'Accessibility service, overlay permissions, and A2A Ask/Allow policy.',
                accent: AssimilisBrand.muted,
                onTap: () => _go(const PermissionsView()),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _tile(IconData icon, String title, String sub, Color accent, Widget page) => HudPanel(
        accent: accent,
        padding: const EdgeInsets.all(12),
        onTap: () => _go(page),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              border: Border.all(color: accent.withValues(alpha: 0.5)),
            ),
            child: Icon(icon, color: accent, size: 20),
          ),
          const Spacer(),
          Text(title.toUpperCase(), style: AssimilisBrand.display(12, w: FontWeight.w700)),
          const SizedBox(height: 3),
          Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(11, color: AssimilisBrand.muted)),
        ]),
      );

  Widget _agentCard({
    required IconData icon,
    required String badge,
    required String title,
    required String sub,
    required Color accent,
    required VoidCallback onTap,
    ShadowAgent? agent,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: HudPanel(
          accent: accent,
          padding: const EdgeInsets.all(14),
          onTap: onTap,
          child: Row(children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                border: Border.all(color: accent.withValues(alpha: 0.5)),
              ),
              child: Icon(icon, color: accent, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(badge, style: AssimilisBrand.label(9, color: accent)),
                const SizedBox(height: 2),
                Text(title, style: AssimilisBrand.body(14, w: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(sub, style: AssimilisBrand.body(12, color: AssimilisBrand.muted)),
                if (agent != null) _sourcePicker(agent, accent),
              ]),
            ),
            const Icon(Icons.chevron_right_rounded, color: AssimilisBrand.faint),
          ]),
        ),
      );
}
