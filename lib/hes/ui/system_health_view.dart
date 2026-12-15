import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../brain/brain_router.dart';
import '../brain/token_meter.dart';
import '../engine/context_radar.dart';
import '../engine/icm_memory.dart';
import '../engine/overlay_engine.dart';
import '../engine/script_engine.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import '../tools/builtin_linux.dart';
import '../tools/phone_toolkit.dart';
import '../tools/self_debugger.dart';
import '../voice/hes_voice.dart';
import 'hes_ui.dart';

/// System → System Health & Organs HUD:
/// Live diagnostic dashboard showing every HES organ (Accessibility, Overlay, Notifications, Exact Alarms,
/// Built-in Linux, Artemis/Phone Toolkit MCP, Floating Core Orb, Fish Voice, Memory, Scripts, Radar) with 1-tap fixes.
class SystemHealthView extends StatefulWidget {
  const SystemHealthView({super.key});
  @override
  State<SystemHealthView> createState() => _SystemHealthViewState();
}

class _SystemHealthViewState extends State<SystemHealthView> {
  bool _a11y = false;
  bool _overlay = false;
  bool _usage = false;
  bool _notif = false;
  bool _exact = false;
  bool _orb = false;
  bool _linuxReady = false;
  int _activeShells = 0;
  bool _loading = true;

  HesController get hes => HesController.to;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final res = await Future.wait<bool>([
      HesNative.accessibilityOn(),
      HesNative.overlayPermissionOn(),
      HesNative.usageAccessOn(),
      HesNative.notificationAccessOn(),
      HesNative.canExactAlarm(),
      HesNative.coreOrbOn(),
      BuiltinLinux.baseReady(),
    ]);
    final shells = await BuiltinLinux.activeShellCount();
    if (!mounted) return;
    setState(() {
      _a11y = res[0];
      _overlay = res[1];
      _usage = res[2];
      _notif = res[3];
      _exact = res[4];
      _orb = res[5];
      _linuxReady = res[6];
      _activeShells = shells;
      _loading = false;
    });
  }

  Future<void> _toggleOrb(bool on) async {
    final err = await HesNative.setCoreOrb(on);
    if (err != null) {
      Hes.toast(err);
      await HesNative.openOverlaySettings();
    } else {
      Hes.toast(on ? 'Floating Core Orb enabled over apps (tap = chat, long-press = screen OCR).' : 'Floating Core Orb hidden.');
    }
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final memCount = IcmMemory(hes.state).facts.length;
    final sb = SoulBodyProfile(hes.state.ext);
    final overlayCount = OverlayEngine(hes.state.ext).all.length;
    final scriptCount = ScriptEngine(hes.state.ext).all.length;
    final radarAlerts = ContextRadar.evaluate(hes.state);
    final tm = TokenMeter.instance;

    Widget row(String name, String detail, bool ok, {String? btn, VoidCallback? onTap}) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SysPanel(
            accent: ok ? Hes.green : Hes.red,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(children: [
              Icon(ok ? Icons.check_circle_outline : Icons.error_outline, color: ok ? Hes.green : Hes.red, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name.toUpperCase(), style: AssimilisBrand.label(10, color: AssimilisBrand.text)),
                  Text(detail, style: AssimilisBrand.label(9, color: Hes.sysSoft)),
                ]),
              ),
              if (btn != null && onTap != null) OutlinedButton(onPressed: onTap, child: Text(btn)),
            ]),
          ),
        );

    return HesPage(
      title: 'System Health HUD',
      subtitle: 'LIVE ORGAN DIAGNOSTICS · CORE ORB · ARTEMIS BRIDGE · TOKENS',
      actions: [IconButton(icon: const Icon(Icons.refresh, size: 18), onPressed: _refresh)],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 90), children: [
              SysPanel(
                accent: Hes.sys,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('FLOATING CORE ORB (OVER ALL APPS)', style: AssimilisBrand.label(11, color: Hes.sys)),
                  subtitle: Text('Translucent edge orb: tap to summon Core chat, long-press to OCR any screen offline.', style: AssimilisBrand.body(11)),
                  value: _orb,
                  onChanged: _toggleOrb,
                ),
              ),
              const SizedBox(height: 8),
              SysPanel(
                accent: hes.wakeWordOn.value ? Hes.green : Hes.sysSoft,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('OFFLINE "HEY HES" / "ARISE" WAKE-WORD', style: AssimilisBrand.label(11, color: hes.wakeWordOn.value ? Hes.green : Hes.sysSoft)),
                  subtitle: Text('Say "Hey HES", "Arise", or "Hey HES put phone on silent" hands-free using on-device recognition.', style: AssimilisBrand.body(11)),
                  value: hes.wakeWordOn.value,
                  onChanged: (v) async {
                    final err = await hes.setWakeWord(v);
                    if (err != null) {
                      Hes.toast(err);
                    } else {
                      Hes.toast(v ? '"Hey HES" wake-word active.' : 'Wake-word stopped.');
                    }
                    if (mounted) setState(() {});
                  },
                ),
              ),
              const SizedBox(height: 10),
              SysPanel(
                accent: Hes.gold,
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('BRAIN & TOKEN TELEMETRY', style: AssimilisBrand.label(10, color: Hes.gold)),
                      const SizedBox(height: 4),
                      Text(
                        'Active brain: ${HesBrain.instance.shortModelLabel}\n'
                        'Tokens: ${TokenMeter.short(tm.session.value)} chat · ${TokenMeter.short(tm.today.value)} today · ${TokenMeter.short(tm.total.value)} total\n'
                        'Voice queue: ${HesVoice.instance.queued.value} waiting · Memory: $memCount facts · Profile: ${sb.filledCount}/${sb.totalFields}\n'
                        'Popups: $overlayCount · Scripts: $scriptCount · Radar alerts: ${radarAlerts.length}',
                        style: AssimilisBrand.body(11),
                      ),
                    ]),
                  ),
                ]),
              ),
              const SizedBox(height: 12),
              row('Phone Control (Accessibility)', _a11y ? 'Active — Artemis navigation & Follow-Me ready' : 'Off — needed for phone automation & Follow-Me', _a11y,
                  btn: _a11y ? null : 'ENABLE', onTap: () async { await HesNative.openAccessibilitySettings(); await _refresh(); }),
              row('Display Over Apps (Overlays)', _overlay ? 'Allowed — Floating Core Orb & popup-games ready' : 'Off — needed for floating popups & Core Orb', _overlay,
                  btn: _overlay ? null : 'ALLOW', onTap: () async { await HesNative.openOverlaySettings(); await _refresh(); }),
              row('Usage Access (Screen Signals)', _usage ? 'Allowed — sleep & screen-time telemetry active' : 'Off — needed for Focus Shield & Context Radar', _usage,
                  btn: _usage ? null : 'ALLOW', onTap: () async { await HesNative.openUsageAccessSettings(); await _refresh(); }),
              row('Notification Listener', _notif ? 'Active — auto-reply & notification feed ready' : 'Off — needed for WhatsApp auto-reply', _notif,
                  btn: _notif ? null : 'ALLOW', onTap: () async { await HesNative.openNotificationAccess(); await _refresh(); }),
              row('Exact Alarms', _exact ? 'Allowed — wake quests & timed routines fire on time' : 'Off — Android may delay alarms', _exact,
                  btn: _exact ? null : 'ALLOW', onTap: () async { await HesNative.openExactAlarmSettings(); await _refresh(); }),
              row('Built-in Linux (Ubuntu + xterm)', _linuxReady ? 'Ready — Node, Python & xterm PTY active' : 'Not installed yet — set up in Built-in Linux', _linuxReady),
              row(
                'Artemis / Phone Toolkit MCP',
                PhoneToolkit.instance.running ? 'Running on port ${PhoneToolkit.port}${PhoneToolkit.instance.lan ? ' (LAN/Tailscale)' : ' (local)'}' : 'Stopped — start so Assimilis & CLIs can drive phone',
                PhoneToolkit.instance.running,
                btn: PhoneToolkit.instance.running ? 'STOP' : 'START',
                onTap: () async {
                  if (PhoneToolkit.instance.running) {
                    await PhoneToolkit.instance.stop();
                  } else {
                    final msg = await PhoneToolkit.instance.start(overLan: true);
                    Hes.toast(msg);
                  }
                  if (mounted) setState(() {});
                },
              ),
              const SizedBox(height: 10),
              SysPanel(
                title: 'SELF-DEBUG CONSOLE (${SelfDebugger.instance.entries.length} ERRORS)',
                accent: SelfDebugger.instance.entries.isEmpty ? Hes.sysSoft : Hes.red,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(
                    SelfDebugger.instance.entries.isEmpty
                        ? 'No runtime errors captured. Secrets (sk-ant-*, Bearer, hes_*) are always scrubbed.'
                        : SelfDebugger.instance.entries
                            .take(5)
                            .map((e) => '• (${e['source']}) ${e['message']}')
                            .join('\n'),
                    style: AssimilisBrand.body(11),
                  ),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    FilledButton.tonal(
                      onPressed: () async {
                        final diag = await SelfDebugger.instance.diagnose();
                        await Clipboard.setData(ClipboardData(text: diag));
                        Hes.toast('Scrubbed diagnostic log copied.');
                      },
                      child: const Text('COPY SCRUBBED LOG'),
                    ),
                    OutlinedButton(
                      onPressed: () async {
                        final diag = await SelfDebugger.instance.diagnose();
                        Hes.toast('Sent scrubbed diagnostics to Core.');
                        await hes.send('Diagnose these scrubbed HES logs and suggest or apply a fix:\n$diag');
                      },
                      child: const Text('ASK CORE TO FIX'),
                    ),
                    if (_activeShells > 0)
                      OutlinedButton(
                        onPressed: () async {
                          final n = await BuiltinLinux.shellStopAll();
                          Hes.toast('Stopped $n Linux shell(s).');
                          await _refresh();
                        },
                        child: Text('KILL SHELLS ($_activeShells)'),
                      ),
                    if (SelfDebugger.instance.entries.isNotEmpty)
                      TextButton(
                        onPressed: () {
                          SelfDebugger.instance.clear();
                          setState(() {});
                        },
                        child: const Text('CLEAR'),
                      ),
                  ]),
                ]),
              ),
            ]),
    );
  }
}
