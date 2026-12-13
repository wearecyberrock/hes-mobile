import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../services/device_info_service.dart';
import '../brain/brain_router.dart';
import '../engine/engine.dart';
import '../engine/models.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import 'hes_ui.dart';

/// The Awakening: name, class and which maxing paths the System builds your dailies around.
class OnboardingView extends StatefulWidget {
  final bool editing;
  const OnboardingView({super.key, this.editing = false});
  @override
  State<OnboardingView> createState() => _OnboardingViewState();
}

class _OnboardingViewState extends State<OnboardingView> {
  late final TextEditingController _name;
  late final TextEditingController _class;
  late final Set<MaxPath> _paths;
  bool _installCore = true;

  HesController get hes => HesController.to;

  @override
  void initState() {
    super.initState();
    final p = hes.state.profile;
    _name = TextEditingController(text: p.name == 'Player' ? '' : p.name);
    _class = TextEditingController(text: p.mainClass);
    _paths = {...p.paths};
  }

  /// The offline brain that fits this phone: LFM2.5 1.2B under 8 GB of RAM, Qwen2.5 3B above.
  static CoreModel get _coreModel {
    final ram = Get.isRegistered<DeviceInfoService>() ? Get.find<DeviceInfoService>().totalRamGB.value : 0.0;
    return CoreModel.recommended((ram * 1024).round());
  }

  static String _blurb(MaxPath p) => switch (p) {
        MaxPath.looksmax => 'Skin, hair, grooming, posture, style',
        MaxPath.moneymax => 'Income, skills that pay, saving, side hustles',
        MaxPath.personalitymax => 'Social reps, confidence, speaking, humour',
        MaxPath.physiquemax => 'Training, protein, sleep, body composition',
        MaxPath.mindmax => 'Deep work, reading, learning, languages',
        MaxPath.disciplinemax => 'Routines, no-scroll, cold showers, early rise',
      };

  Future<void> _done() async {
    final p = hes.state.profile;
    p.name = _name.text.trim().isEmpty ? 'Player' : _name.text.trim();
    final cls = _class.text.trim().isEmpty ? 'Awakened' : _class.text.trim();
    if (cls != p.mainClass) p.classAuto = Profile.genericClass(cls);
    p.mainClass = cls;
    final changedPaths = p.paths.toSet().difference(_paths).isNotEmpty || _paths.difference(p.paths.toSet()).isNotEmpty;
    p.paths = _paths.toList();
    if (changedPaths || !p.onboarded) {
      // Rebuild the daily templates around the chosen paths; custom (AI/user) dailies stay.
      final custom = hes.state.dailies.where((d) => d.id.startsWith('d-ai-') || d.id.startsWith('d-user-')).toList();
      hes.state.dailies = [...HesEngine.dailiesFor(p.paths), ...custom];
      hes.e.reissueToday();
    }
    final first = !p.onboarded;
    p.onboarded = true;
    hes.e.event('system', first ? 'The System awakened for ${p.name}' : 'Profile updated');
    hes.changed();
    if (first) {
      await [Permission.notification, Permission.microphone].request();
      if (!await HesNative.accessibilityOn()) {
        Hes.toast('Next: turn on HES Phone Control so the shield and phone tasks work.');
      }
      await hes.reconcile();
      if (_installCore) {
        try {
          if (!await HesBrain.instance.coreInstalled()) {
            final r = await HesBrain.instance.installCore(_coreModel);
            Hes.toast(r.startsWith('ERROR') ? 'System Core download failed. Retry in System > Brain.' : 'Installing the System Core. Progress is in System > Brain.');
          }
        } catch (_) {}
      }
      hes.announce([
        SystemNotice('SYSTEM', 'PLAYER REGISTERED', 'Welcome, ${p.name}. Your daily quests are ready. Fail them and there will be a penalty.', NoticeLevel.gold),
      ]);
    }
    if (widget.editing) Get.back();
  }

  @override
  Widget build(BuildContext context) {
    return HesPage(
      title: widget.editing ? 'Profile' : 'Awakening',
      subtitle: widget.editing ? null : 'YOU HAVE BEEN CHOSEN AS A PLAYER',
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (!widget.editing)
          SysPanel(
            child: Text(
              'The System turns your real life into quests. It issues daily quests at 04:00, rewards you with XP, coins and stats, '
              'warns you when you drift, and acts on your phone when you ask. Everything stays on this phone unless you pair your Assimilis.',
              style: AssimilisBrand.body(13),
            ),
          ),
        const SizedBox(height: 14),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Player name')),
        const SizedBox(height: 10),
        TextField(controller: _class, decoration: const InputDecoration(labelText: 'Class (e.g. Shadow Builder, Founder, Athlete)')),
        const SysHeader('Maxing paths'),
        Text('Pick what to max. Your dailies are built from these.', style: AssimilisBrand.label(10)),
        const SizedBox(height: 8),
        for (final p in MaxPath.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: SysPanel(
              accent: _paths.contains(p) ? Hes.statColor(p.stat) : AssimilisBrand.line,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              onTap: () => setState(() => _paths.contains(p) ? _paths.remove(p) : _paths.add(p)),
              child: Row(children: [
                Icon(_paths.contains(p) ? Icons.check_box : Icons.check_box_outline_blank, color: Hes.statColor(p.stat)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${p.label.toUpperCase()}  · ${p.stat.name}', style: AssimilisBrand.label(12, color: AssimilisBrand.text)),
                    Text(_blurb(p), style: AssimilisBrand.label(9)),
                  ]),
                ),
              ]),
            ),
          ),
        if (!widget.editing) ...[
          const SysHeader('Offline brain'),
          SysPanel(
            accent: _installCore ? Hes.sys : AssimilisBrand.line,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            onTap: () => setState(() => _installCore = !_installCore),
            child: Row(children: [
              Icon(_installCore ? Icons.check_box : Icons.check_box_outline_blank, color: Hes.sys),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('INSTALL SYSTEM CORE · ${_coreModel.size}', style: AssimilisBrand.label(12, color: AssimilisBrand.text)),
                  Text('${_coreModel.name}, picked for this phone. Lets HES think with no internet. Downloads in the background; Wi-Fi recommended.',
                      style: AssimilisBrand.label(9)),
                ]),
              ),
            ]),
          ),
        ],
        const SizedBox(height: 14),
        FilledButton(onPressed: _done, child: Text(widget.editing ? 'SAVE' : 'ACCEPT')),
      ]),
    );
  }
}
