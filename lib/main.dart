import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'hes/hes_alerts.dart';
import 'hes/hes_view.dart';
import 'hub/brand.dart';
import 'links/hermes_link.dart';

/// Standalone HES Mobile (`com.assimilis.hes`).
/// Syncs with Assimilis V2 (`/assimilis-api/v1/hes/*` or `/v1/hes/*`) and delivers
/// Manhwa-style `[ SYSTEM ]` alerts both in-app and in the background via WorkManager.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  await HesAlerts.instance.init();
  unawaited(HesAlerts.instance.syncBackgroundWorker());
  runApp(const HesMobileApp());
}

class HesMobileApp extends StatelessWidget {
  const HesMobileApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'HES',
      debugShowCheckedModeBanner: false,
      theme: AssimilisBrand.theme(),
      home: const _HesShell(),
    );
  }
}

class _HesShell extends StatefulWidget {
  const _HesShell();
  @override
  State<_HesShell> createState() => _HesShellState();
}

class _HesShellState extends State<_HesShell> {
  final _viewKey = GlobalKey<HesViewState>();

  Future<void> _connectVps() async {
    final link = HermesLink.instance;
    final savedUrl = await link.url;
    final savedUser = await link.username;
    var allowHttp = await link.allowHttp;
    final urlCtrl = TextEditingController(text: savedUrl.isEmpty ? 'https://elevedenbot.tech' : savedUrl);
    final userCtrl = TextEditingController(text: savedUser);
    final pwCtrl = TextEditingController();
    String? feedback;
    bool busy = false;
    bool isError = false;

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: AssimilisBrand.graphite,
          title: Text('[ SYSTEM ] ASSIMILIS V2 LINK', style: AssimilisBrand.display(15, w: FontWeight.w700)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Sign in to your Assimilis V2 server for live stats, quests, calendar, money & background [ SYSTEM ] alerts.',
                  style: AssimilisBrand.body(12, color: AssimilisBrand.muted),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Server URL',
                    hintText: 'https://elevedenbot.tech',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: userCtrl,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Username'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: pwCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: 'Password',
                    hintText: savedUser.isNotEmpty ? 'Leave blank to keep saved password' : null,
                  ),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text('Allow HTTP (LAN / local dev)', style: AssimilisBrand.body(12)),
                  value: allowHttp,
                  onChanged: (v) => setDlg(() => allowHttp = v),
                ),
                if (feedback != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      feedback!,
                      style: AssimilisBrand.label(11, color: isError ? AssimilisBrand.red : AssimilisBrand.mint),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            if (savedUrl.isNotEmpty)
              TextButton(
                onPressed: busy
                    ? null
                    : () async {
                        await link.disconnect();
                        await HesAlerts.instance.cancelBackgroundWorker();
                        if (ctx.mounted) Navigator.pop(ctx);
                        await _viewKey.currentState?.refresh();
                      },
                child: Text('Disconnect', style: TextStyle(color: AssimilisBrand.red)),
              ),
            TextButton(onPressed: busy ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      setDlg(() {
                        busy = true;
                        feedback = 'Authenticating with Assimilis V2...';
                        isError = false;
                      });
                      try {
                        await link.configure(urlCtrl.text, userCtrl.text, pwCtrl.text, allowHttp: allowHttp);
                        final msg = await link.testConnection();
                        await HesAlerts.instance.syncBackgroundWorker();
                        setDlg(() {
                          feedback = msg;
                          isError = false;
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        await _viewKey.currentState?.refresh();
                      } catch (e) {
                        setDlg(() {
                          busy = false;
                          feedback = '$e';
                          isError = true;
                        });
                      }
                    },
              child: Text(busy ? 'Connecting...' : 'Connect'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        HesView(key: _viewKey, onOpenConnection: _connectVps),
        Positioned(
          right: 12,
          bottom: 16,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FloatingActionButton.small(
                heroTag: 'hes_vps',
                backgroundColor: AssimilisBrand.panel,
                foregroundColor: AssimilisBrand.violetSoft,
                tooltip: 'Assimilis V2 Link',
                onPressed: _connectVps,
                child: const Icon(Icons.cloud_sync_rounded),
              ),
              const SizedBox(width: 8),
              FloatingActionButton.small(
                heroTag: 'hes_alert',
                backgroundColor: AssimilisBrand.panel,
                foregroundColor: AssimilisBrand.red,
                tooltip: 'Test [ SYSTEM ] Alert',
                onPressed: () => HesSystemPopup.show(
                  context,
                  tag: 'DAILY QUEST',
                  title: 'STRENGTH TRAINING',
                  body: 'Your HES directives are active on this device. Complete today\'s quests to avoid penalty.',
                ),
                child: const Icon(Icons.bolt_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
