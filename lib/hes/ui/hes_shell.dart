import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../engine/biometric_raids.dart';
import '../engine/engine.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import '../voice/hes_voice.dart';
import '../wahgwan/laptop_link.dart';
import '../wahgwan/wahgwan_tab.dart';
import 'core_tab.dart';
import 'hes_ui.dart';
import 'holo_widgets.dart';
import 'launcher_view.dart';
import 'onboarding_view.dart';
import 'quests_tab.dart';
import 'status_tab.dart';
import 'system_tab.dart';

/// Root of the app. Onboarding first; then either the home screen (when HES is the phone's home app)
/// or the five tabs: STATUS · QUESTS · CORE · WAHGWAN · SYSTEM. System notices and a ringing alarm float above everything.
class HesShell extends StatefulWidget {
  const HesShell({super.key});
  @override
  State<HesShell> createState() => _HesShellState();
}

class _HesShellState extends State<HesShell> {
  final _home = false.obs; // showing the launcher home screen
  final _tab = 0.obs;

  HesController get hes => HesController.to;

  late final Worker _coreAsk;

  @override
  void dispose() {
    _coreAsk.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _coreAsk = ever(hes.coreAsk, (_) {
      _home.value = false;
      _tab.value = 2; // Core tab
    });
    HesNative.launchedAsHome().then((v) => _home.value = v);
    HesNative.listen(
      (m) async {
        switch (m) {
          case 'homePressed':
            Get.until((r) => r.isFirst);
            _home.value = true;
          case 'alarmRinging':
            await hes.reconcile();
          case 'notificationPosted' || 'securityEvent':
            hes.nativeEvent(m);
          case 'orbTap' || 'coreOrbTap':
            Get.until((r) => r.isFirst);
            _home.value = false;
            _tab.value = 2; // Core tab
          case 'sharedInput':
            Get.until((r) => r.isFirst);
            _home.value = false;
            _tab.value = 2; // Core tab
          case 'coreOrbOcr':
            Get.until((r) => r.isFirst);
            _home.value = false;
            _tab.value = 2; // Core tab
            await hes.send('read my screen');
        }
      },
      onEvent: (method, args) async {
        if (method == 'overlayEvent') {
          await hes.handleOverlayEvent(args);
        } else if (method == 'wakeWord') {
          Get.until((r) => r.isFirst);
          _home.value = false;
          _tab.value = 2; // Core tab
          await hes.handleWakeWord(args);
        } else if (method == 'orbAsk') {
          await hes.handleOrbAsk(args);
        } else if (method == 'orbHush') {
          await HesVoice.instance.stop();
        } else if (method == 'orbVisionAsk') {
          await hes.handleOrbVisionAsk(args);
        } else if (method == 'orbLiveWatch') {
          await hes.handleOrbLiveWatch(args);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Hes.theme(),
      child: Obx(() {
        hes.rev.value;
        final Widget body;
        if (!hes.state.profile.onboarded) {
          body = const OnboardingView();
        } else if (_home.value) {
          body = HomeScreen(onOpenSystem: () => _home.value = false);
        } else {
          body = _tabs();
        }
        return Stack(children: [
          Positioned.fill(child: body),
          const Positioned.fill(child: _Notices()),
          if (hes.alarmRinging.value != null) const Positioned.fill(child: _AlarmRing()),
        ]);
      }),
    );
  }

  Widget _tabs() {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_tab.value != 0) {
          _tab.value = 0;
        } else if (await HesNative.isDefaultHome()) {
          _home.value = true;
        } else {
          await SystemNavigator.pop();
        }
      },
      child: Obx(() {
        hes.rev.value;
        final hasRaid = BiometricRaidEngine(hes.state.ext).activeRaids.isNotEmpty;
        final ww = hes.wakeWordOn.value;
        return Scaffold(
          backgroundColor: Hes.bg,
          resizeToAvoidBottomInset: true,
          appBar: _tab.value == 2
              ? null
              : AppBar(
                  backgroundColor: Hes.bg,
                  centerTitle: true,
                  toolbarHeight: 46,
                  title: Text(const ['[ STATUS ]', '[ QUESTS ]', '', '[ WAHGWAN ]', '[ SYSTEM ]'][_tab.value],
                      style: AssimilisBrand.display(15, color: Hes.sysSoft).copyWith(shadows: [const Shadow(color: Hes.sys, blurRadius: 12)])),
                  actions: [
                    if (_tab.value == 1) IconButton(onPressed: showAddQuest, icon: const Icon(Icons.add, color: Hes.sysSoft)),
                  ],
                ),
          body: Stack(children: [
            const Positioned.fill(child: CustomPaint(painter: SysGrid())),
            Positioned.fill(
              child: SafeArea(
                bottom: false,
                top: _tab.value == 2,
                child: IndexedStack(
                  index: _tab.value,
                  children: [
                    const StatusTab(),
                    const QuestsTab(),
                    CoreTab(active: _tab.value == 2),
                    WahgwanTab(active: _tab.value == 3),
                    const SystemTab(),
                  ],
                ),
              ),
            ),
          ]),
          bottomNavigationBar: HoloNavDock(
            index: _tab.value,
            onSelect: (i) => _tab.value = i,
            bossActive: hasRaid,
            wakeWordOn: ww,
            waiting: LaptopLink.instance.waiting.value,
          ),
        );
      }),
    );
  }
}

/// [ SYSTEM ] notice windows that slide in at the top and fade after a few seconds.
class _Notices extends StatelessWidget {
  const _Notices();
  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Obx(() {
          final list = hes.notices.toList();
          if (list.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Column(mainAxisSize: MainAxisSize.min, children: [for (final n in list.reversed.take(3)) _NoticeCard(n, key: ObjectKey(n))]),
          );
        }),
      ),
    );
  }
}

class _NoticeCard extends StatefulWidget {
  final SystemNotice n;
  const _NoticeCard(this.n, {super.key});
  @override
  State<_NoticeCard> createState() => _NoticeCardState();
}

class _NoticeCardState extends State<_NoticeCard> {
  Timer? _t;
  @override
  void initState() {
    super.initState();
    _t = Timer(Duration(seconds: widget.n.level == NoticeLevel.urgent ? 9 : 6), () => HesController.to.dismissNotice(widget.n));
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Hes.noticeColor(widget.n.level);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutBack,
      builder: (_, v, child) => Opacity(opacity: v.clamp(0, 1), child: Transform.scale(scale: 0.9 + 0.1 * v, child: child)),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        // The notices float above the Scaffold, so they need their own Material for text styles.
        child: Material(
          type: MaterialType.transparency,
          child: GestureDetector(
          onTap: () => HesController.to.dismissNotice(widget.n),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xEE171026),
              border: Border.all(color: c),
              boxShadow: [BoxShadow(color: c.withValues(alpha: 0.4), blurRadius: 22)],
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('[ ${widget.n.tag} ]', style: AssimilisBrand.label(9, color: c)),
              const SizedBox(height: 4),
              Text(widget.n.title, style: AssimilisBrand.display(14, color: AssimilisBrand.text).copyWith(shadows: [Shadow(color: c, blurRadius: 10)])),
              const SizedBox(height: 4),
              Text(widget.n.body, style: AssimilisBrand.body(12, color: AssimilisBrand.muted)),
            ]),
          ),
        ),
        ),
      ),
    );
  }
}

/// Full-screen wake quest shown when an alarm rings.
class _AlarmRing extends StatelessWidget {
  const _AlarmRing();
  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    final a = hes.alarmRinging.value ?? const {};
    final alarm = hes.state.alarms.where((x) => x.id == a['id']).firstOrNull;
    final now = DateTime.now();
    return Material(
      color: const Color(0xF20A0712),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            const Spacer(),
            Text('[ SYSTEM // WAKE QUEST ]', style: AssimilisBrand.label(12, color: Hes.sysSoft)),
            const SizedBox(height: 12),
            Text(hm(now.hour, now.minute), style: AssimilisBrand.display(64).copyWith(shadows: [const Shadow(color: Hes.sys, blurRadius: 24)])),
            const SizedBox(height: 8),
            Text(alarm?.label ?? 'Wake up', style: AssimilisBrand.display(18, color: Hes.sysSoft)),
            const SizedBox(height: 16),
            Text('Rise within 5 minutes for the full reward. Lingering costs XP.', textAlign: TextAlign.center, style: AssimilisBrand.body(14, color: AssimilisBrand.muted)),
            const Spacer(),
            SizedBox(
              width: double.infinity,
              height: 64,
              child: FilledButton(
                onPressed: () {
                  HesVoice.instance.stop();
                  hes.dismissAlarm();
                },
                child: Text('I AM AWAKE', style: AssimilisBrand.display(16, color: Hes.sysSoft)),
              ),
            ),
            const SizedBox(height: 24),
          ]),
        ),
      ),
    );
  }
}
