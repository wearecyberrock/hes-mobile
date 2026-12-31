import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../engine/wake_scan.dart';
import '../hes_controller.dart';
import '../voice/hes_voice.dart';
import 'hes_ui.dart';

/// The ringing alarm. A wake alarm asks "are you up?"; any other alarm is a reminder with DONE and SNOOZE.
/// With "scan to stop" on, a wake alarm stops when the code in the bathroom is scanned (or the long line is typed).
class AlarmRing extends StatefulWidget {
  const AlarmRing({super.key});
  @override
  State<AlarmRing> createState() => _AlarmRingState();
}

class _AlarmRingState extends State<AlarmRing> {
  bool scanning = false, typing = false;
  String said = '';

  void _way({required bool scan}) => setState(() {
        scanning = scan;
        typing = !scan;
        said = '';
      });

  void _stop() {
    unawaited(HesVoice.instance.stop());
    unawaited(HesController.to.dismissAlarm());
  }

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    final a = hes.alarmRinging.value ?? const {};
    final alarm = hes.state.alarms.where((x) => x.id == a['id']).firstOrNull;
    final now = DateTime.now(), wake = hes.ringingIsWake, scan = WakeScan(hes.state.ext);
    final mustScan = wake && scan.on;
    Widget button(String t, VoidCallback go, {bool big = true}) => SizedBox(
          width: double.infinity,
          height: big ? 64 : 48,
          child: big ? FilledButton(onPressed: go, child: Text(t, style: AssimilisBrand.display(16, color: Hes.sysSoft))) : OutlinedButton(onPressed: go, child: Text(t)),
        );
    return Material(
      color: const Color(0xF20A0712),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            const Spacer(),
            Text(wake ? '[ SYSTEM // WAKE QUEST ]' : '[ SYSTEM // REMINDER ]', style: AssimilisBrand.label(12, color: Hes.sysSoft)),
            const SizedBox(height: 12),
            Text(hm(now.hour, now.minute), style: AssimilisBrand.display(64).copyWith(shadows: [const Shadow(color: Hes.sys, blurRadius: 24)])),
            const SizedBox(height: 8),
            Text(alarm?.label ?? 'Reminder', textAlign: TextAlign.center, style: AssimilisBrand.display(18, color: Hes.sysSoft)),
            const SizedBox(height: 16),
            if (wake)
              Text(mustScan ? 'Scan your ${scan.place} code to stop it.' : 'Rise within 5 minutes for the full reward. Lingering costs XP.',
                  textAlign: TextAlign.center, style: AssimilisBrand.body(14, color: AssimilisBrand.muted)),
            if (mustScan && scanning)
              Expanded(
                flex: 4,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: MobileScanner(
                    onDetect: (c) {
                      final got = c.barcodes.map((b) => b.rawValue ?? '').where((x) => x.isNotEmpty);
                      if (got.any(scan.matches)) {
                        _stop();
                      } else if (got.isNotEmpty && said.isEmpty) {
                        setState(() => said = 'That is not the ${scan.place} code.');
                      }
                    },
                    errorBuilder: (_, __) => const Center(child: Text('The camera did not open. Type the line instead.')),
                  ),
                ),
              ),
            if (mustScan && typing) ...[
              const SizedBox(height: 14),
              Text(WakeScan.line, textAlign: TextAlign.center, style: AssimilisBrand.body(15, w: FontWeight.w600)),
              const SizedBox(height: 8),
              TextField(
                autofocus: true,
                minLines: 1,
                maxLines: 3,
                decoration: const InputDecoration(hintText: 'Type the line above'),
                onChanged: (v) => WakeScan.typed(v) ? _stop() : null,
              ),
            ],
            if (said.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(said, style: AssimilisBrand.body(13, color: Hes.red))),
            const Spacer(),
            if (!wake) ...[
              button('DONE', _stop),
              const SizedBox(height: 10),
              button('SNOOZE 10 MIN', () => unawaited(hes.snoozeAlarm()), big: false),
            ] else if (mustScan) ...[
              if (!scanning) button('SCAN THE CODE', () => _way(scan: true)),
              const SizedBox(height: 10),
              if (!typing) button('I CANNOT SCAN', () => _way(scan: false), big: false),
            ] else
              button('I AM AWAKE', _stop),
            const SizedBox(height: 24),
          ]),
        ),
      ),
    );
  }
}

/// Setting up "scan to stop": any barcode already in the bathroom works, or HES's own code on paper.
class WakeScanView extends StatefulWidget {
  const WakeScanView({super.key});
  @override
  State<WakeScanView> createState() => _WakeScanViewState();
}

class _WakeScanViewState extends State<WakeScanView> {
  bool scanning = false;

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to, scan = WakeScan(hes.state.ext);
    void save(VoidCallback f) {
      setState(f);
      hes.changed();
    }

    return HesPage(
      title: 'Scan to stop',
      subtitle: 'YOUR WAKE ALARM STOPS WHEN YOU ARE OUT OF BED',
      body: ListView(padding: const EdgeInsets.all(14), children: [
        SysPanel(
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: scan.on,
            title: const Text('Scan a code to stop the wake alarm'),
            subtitle: Text(scan.code.isEmpty ? 'Pick a code first.' : 'Only wake alarms. If the camera or the code fails, you can type one long line instead.'),
            onChanged: scan.code.isEmpty ? null : (v) => save(() => scan.on = v),
          ),
        ),
        const SizedBox(height: 12),
        SysPanel(
          title: '1 · USE SOMETHING ALREADY THERE',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Scan any barcode that stays in the bathroom, like the toothpaste box or the soap. That becomes your code.', style: AssimilisBrand.body(13)),
            const SizedBox(height: 10),
            if (scanning)
              SizedBox(
                height: 260,
                child: MobileScanner(
                  onDetect: (c) {
                    final v = c.barcodes.map((b) => b.rawValue ?? '').where((x) => x.isNotEmpty).firstOrNull;
                    if (v == null || !scanning) return;
                    save(() {
                      scanning = false;
                      scan.use(v);
                      scan.on = true;
                    });
                    Hes.toast('Saved. Your wake alarm now stops with that code.');
                  },
                  errorBuilder: (_, __) => const Center(child: Text('Allow the camera for HES first.')),
                ),
              )
            else
              FilledButton(onPressed: () => setState(() => scanning = true), child: Text(scan.code.isEmpty ? 'SCAN A BARCODE' : 'SCAN ANOTHER ONE')),
          ]),
        ),
        const SizedBox(height: 12),
        SysPanel(
          title: '2 · OR STICK UP THIS CODE',
          child: Column(children: [
            Container(color: Colors.white, padding: const EdgeInsets.all(12), child: QrImageView(data: scan.own, size: 200, padding: EdgeInsets.zero)),
            const SizedBox(height: 10),
            Text('Screenshot it, print it and tape it to the mirror.', style: AssimilisBrand.body(13)),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () => save(() {
                scan.use(scan.own);
                scan.on = true;
              }),
              child: Text(scan.code == scan.own ? 'IN USE' : 'USE THIS ONE'),
            ),
          ]),
        ),
      ]),
    );
  }
}
