import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../hes_controller.dart';
import '../voice/hes_voice.dart';
import 'hes_ui.dart';

/// The living Core: the exact VPS Assimilis Core (assets/core/*.js) in a transparent web view.
/// It listens while the mic is open, thinks while the brain works, and pulses with every spoken line.
class CoreView extends StatefulWidget {
  final double height;
  final RxBool? listening;
  final bool interactive;
  final String? caption;
  final bool active;
  const CoreView({super.key, this.height = 260, this.listening, this.interactive = true, this.caption, this.active = true});

  /// Screenshot tests have no web view: stills of the Core to show instead, by caption.
  @visibleForTesting
  static Map<String?, ImageProvider> debugStills = {};

  @override
  State<CoreView> createState() => _CoreViewState();
}

class _CoreViewState extends State<CoreView> with WidgetsBindingObserver {

  WebViewController? _web;
  bool _ready = false;
  final _subs = <Worker>[];
  Timer? _beat;
  String _state = 'idle';
  int _graphRev = -1;
  AppLifecycleState _appState = AppLifecycleState.resumed;
  bool? _paused;

  HesController get hes => HesController.to;

  bool get _shouldRun => widget.active && _appState == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS) return;
    final WebViewController c;
    try {
      c = WebViewController();
    } catch (_) {
      return; // no web view on this platform (tests, desktop): the static orb stands in
    }
    c
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..addJavaScriptChannel('HES', onMessageReceived: (m) {
        try {
          final j = jsonDecode(m.message) as Map;
          if (j['ready'] == true) {
            _ready = true;
            _paused = null;
            _syncPause();
            _push(force: true);
          }
        } catch (_) {}
      })
      ..loadFlutterAsset('assets/core/core.html');
    _web = c;
    _subs
      ..add(ever(hes.rev, (_) => _push()))
      ..add(ever(hes.busy, (_) => _push()))
      ..add(ever(HesVoice.instance.speaking, (_) => _push()));
    if (widget.listening != null) _subs.add(ever(widget.listening!, (_) => _push()));
  }

  @override
  void didUpdateWidget(covariant CoreView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _syncPause();
      if (_shouldRun) _push();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appState = state;
    _syncPause();
  }

  void _syncPause() {
    if (!_ready) return;
    final wantPaused = !_shouldRun;
    if (_paused == wantPaused) return;
    _paused = wantPaused;
    if (wantPaused) _beat?.cancel();
    _js('hesPause($wantPaused)');
  }

  void _js(String code) {
    if (_ready) _web?.runJavaScript(code).catchError((_) {});
  }

  void _push({bool force = false}) {
    if (!_ready || !_shouldRun) return;
    if (force || _graphRev != hes.rev.value) {
      _graphRev = hes.rev.value;
      _js('hesGraph(${jsonEncode(coreGraph(hes.state, assimilis: true))})');
    }
    final speaking = HesVoice.instance.speaking.value;
    final st = (widget.listening?.value ?? false)
        ? 'listening'
        : hes.busy.value
            ? 'thinking'
            : speaking
                ? 'speaking'
                : 'idle';
    if (force || st != _state) {
      _state = st;
      _js("hesState('$st')");
    }
    _beat?.cancel();
    if (speaking && _shouldRun) {
      var i = 0;
      _beat = Timer.periodic(const Duration(milliseconds: 260), (_) => _js('hesBeat(${0.45 + (i++ % 3) * 0.2})'));
    }
  }

  /// Lets screens make the Core morph (check, exclaim, spark, wave...).
  void react(String kind) => _js("hesReact('$kind')");

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final s in _subs) {
      s.dispose();
    }
    _beat?.cancel();
    _js('hesPause(true)');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final web = _web;
    return SizedBox(
      height: widget.height,
      child: Stack(children: [
        Positioned.fill(
          child: web == null
              ? (CoreView.debugStills[widget.caption] != null
                  ? Image(image: CoreView.debugStills[widget.caption]!, fit: BoxFit.cover)
                  : const Center(child: Icon(Icons.blur_circular, size: 96, color: Hes.sys)))
              : IgnorePointer(ignoring: !widget.interactive, child: WebViewWidget(controller: web)),
        ),
        if (widget.caption != null)
          Positioned(
            left: 10,
            top: 4,
            child: Obx(() {
              final st = (widget.listening?.value ?? false)
                  ? 'LISTENING'
                  : hes.busy.value
                      ? 'THINKING'
                      : HesVoice.instance.speaking.value
                          ? 'SPEAKING'
                          : 'ONLINE';
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xAA0E0A18),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text('[ ${widget.caption} // $st ]', style: AssimilisBrand.label(8.5, color: Hes.sysSoft.withValues(alpha: 0.9))),
              );
            }),
          ),
      ]),
    );
  }
}
