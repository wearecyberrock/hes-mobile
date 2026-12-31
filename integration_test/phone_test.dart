import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/native/hes_native.dart';
import 'package:hes/hes/ui/self_pages.dart';
import 'package:hes/main.dart' as app;
import 'package:integration_test/integration_test.dart';

/// HES on a real Android (the emulator in .github/workflows/emulator.yml): it starts, the Kotlin side answers, and every
/// page opens. The unit tests fake all of that.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('HES starts, Android answers, every page opens', (t) async {
    // HES puts in its own error catcher at start. The test needs this one back, or a broken page would go unseen.
    final onError = FlutterError.onError;
    app.main();
    for (var i = 0; i < 60 && !Get.isRegistered<HesController>(); i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(Get.isRegistered<HesController>(), isTrue, reason: 'HES did not start in a minute');
    await t.pump(const Duration(seconds: 5));
    FlutterError.onError = onError;
    expect(find.byType(MaterialApp), findsWidgets);

    final at = await HesNative.alertSet({'id': 'emulator', 'title': 'Test', 'body': 'Test', 'at': DateTime.now().add(const Duration(hours: 1)).toIso8601String(), 'style': 'banner', 'buttons': const [{'label': 'OK', 'as': 'done'}]});
    expect(at, greaterThan(DateTime.now().millisecondsSinceEpoch), reason: 'Android did not take the reminder');
    await HesNative.alertCancel('emulator');
    final share = await HesNative.shareReceive('Emulator');
    expect(share['ok'], isTrue, reason: '$share');
    await HesNative.shareStop();
    expect(await HesNative.earsOn(), isFalse);

    final broken = <String>[];
    for (final p in SelfPages.pages.entries) {
      debugPrint('PAGE ${p.key}');
      final nav = Get.key.currentState!;
      nav.push(MaterialPageRoute<void>(builder: (_) => p.value.$2()));
      await t.pump(const Duration(milliseconds: 700));
      await t.pump(const Duration(milliseconds: 700));
      final e = t.takeException();
      if (e != null) broken.add('${p.key}: ${'$e'.split('\n').first}');
      nav.popUntil((r) => r.isFirst);
      await t.pump(const Duration(milliseconds: 500));
      t.takeException();
    }
    expect(broken, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 12)));
}
