import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/engine/biometric_raids.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/signals/live_telemetry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('live sensors run only while somebody looks, or a raid is counting', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.assimilis.hes/system'), (c) async {
      calls.add(c.method);
      return null;
    });
    final t = LiveTelemetry.instance;
    await t.acquire();
    expect(t.active.value, isTrue);
    await t.away(true);
    expect(t.active.value, isFalse, reason: 'the screen went off or another app opened');
    await t.away(false);
    expect(t.active.value, isTrue);
    t.needed = () => true;
    await t.away(true);
    expect(t.active.value, isTrue, reason: 'steps to unlock an app are still counted');
    await t.release();
    expect(t.active.value, isFalse);
    await t.away(false);
    expect(t.active.value, isFalse, reason: 'nobody asked for it');
  });

  test('a raid left behind yesterday is over', () {
    final ext = <String, dynamic>{}, r = BiometricRaidEngine(ext);
    r.start(BiometricRaid.fromJson({'id': 'a', 'title': 'x', 'mode': 'hr_zone'}));
    r.forget(DateTime.now().millisecondsSinceEpoch);
    expect(r.activeRaids, hasLength(1));
    r.forget(DateTime.now().add(const Duration(days: 2)).millisecondsSinceEpoch);
    expect(r.activeRaids, isEmpty);
  });

  test('the every-minute work waits only on a dark phone, and never longer than five minutes', () {
    final t = DateTime(2027, 1, 2, 3, 7), ms = t.millisecondsSinceEpoch;
    bool wait({bool seen = false, bool lit = false, DateTime? now, int ago = 60000}) => HesController.mayWait(seen: seen, lit: lit, now: now ?? t, lastMs: ms - ago);
    expect(wait(), isTrue);
    expect(wait(seen: true), isFalse);
    expect(wait(lit: true), isFalse);
    expect(wait(now: DateTime(2027, 1, 2, 3, 10)), isFalse);
    expect(wait(ago: 400000), isFalse);
  });

  test('the long part of the prompt stays the same when the day moves on', () {
    final e = HesEngine(HesEngine.newPlayer(name: 'Jin'));
    final a = HesBrain.systemPrompt(e);
    e.s.coins += 500;
    e.s.streak += 3;
    final b = HesBrain.systemPrompt(e);
    var same = 0;
    while (same < a.length && same < b.length && a[same] == b[same]) {
      same++;
    }
    expect(same / a.length, greaterThan(.6));
  });
}
