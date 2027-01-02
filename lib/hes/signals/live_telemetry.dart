import 'dart:async';

import 'package:get/get.dart';

import '../native/hes_native.dart';

/// Reactive real-time telemetry from Android sensors + paired Samsung Watch / Wear OS / BLE heart-rate devices.
/// Steps bar ticks up live as you walk; stops automatically when listeners detach so it uses zero idle battery.
class LiveTelemetry {
  LiveTelemetry._();
  static final LiveTelemetry instance = LiveTelemetry._();

  final active = false.obs;
  final steps = 0.obs;
  final stepGoal = 8000.obs;
  final heartRate = 0.0.obs;
  final activity = 'still'.obs;
  final lightLux = 0.0.obs;
  final battery = (-1).obs;
  final charging = false.obs;
  final wearables = <String>[].obs;

  Timer? _timer;
  int _refs = 0;

  bool _away = false;

  /// True while something has to be counted with HES out of sight (a running raid).
  bool Function()? needed;

  Future<void> acquire() async {
    _refs++;
    if (_refs > 1 && active.value) return;
    await _run();
  }

  Future<void> _run() async {
    final every = _refs == 0 ? 0 : !_away ? 1 : needed?.call() == true ? 5 : 0;
    _timer?.cancel();
    _timer = null;
    if (every == 0) {
      if (!active.value) return;
      active.value = false;
      return HesNative.stopLiveTelemetry();
    }
    _timer = Timer.periodic(Duration(seconds: every), (_) => pollOnce());
    if (active.value) return;
    active.value = true;
    await HesNative.startLiveTelemetry();
    await pollOnce();
  }

  /// HES left the screen, or came back. Sensors nobody looks at are switched off.
  Future<void> away(bool v) async {
    if (v == _away) return;
    _away = v;
    await _run();
  }

  Future<void> release() async {
    _refs = (_refs - 1).clamp(0, 1000);
    if (_refs == 0) await _run();
  }

  /// Optional 1 Hz listener for real-time consumers (Biometric Boss Raids & Step-to-Unlock Gates).
  void Function(int steps, double heartRate, String activity)? onTick;

  Future<void> pollOnce() async {
    final m = await HesNative.readLiveTelemetry();
    if (m == null) return;
    steps.value = (m['steps'] as num?)?.toInt() ?? steps.value;
    heartRate.value = (m['heartRate'] as num?)?.toDouble() ?? heartRate.value;
    activity.value = '${m['activity'] ?? 'still'}';
    lightLux.value = (m['lightLux'] as num?)?.toDouble() ?? lightLux.value;
    battery.value = (m['battery'] as num?)?.toInt() ?? battery.value;
    charging.value = m['charging'] == true;
    final w = (m['wearables'] as List?)?.map((e) => '$e').toList() ?? const <String>[];
    wearables.assignAll(w);
    onTick?.call(steps.value, heartRate.value, activity.value);
  }
}
