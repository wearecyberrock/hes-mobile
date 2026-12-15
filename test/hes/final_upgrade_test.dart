import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/engine/addon_builder.dart';
import 'package:hes/hes/engine/addon_perms.dart';
import 'package:hes/hes/engine/addons.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/phone/auto_mode.dart';
import 'package:hes/hes/tools/builtin_linux.dart';
import 'package:hes/hes/tools/image_generator.dart';
import 'package:hes/hes/tools/self_debugger.dart';
import 'package:hes/hes/ui/addon_view.dart';
import 'package:hes/hes/ui/hes_shell.dart';
import 'package:hes/hes/ui/hes_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 1 — Claude OAuth token extraction & sanitization', () {
    test('extractClaudeToken & sanitizeClaudeToken strip glued prose suffix cleanly', () {
      const cleanToken = 'sk-ant-oat01-AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_abc-DEF1234567890_AA';
      const gluedPty = 'Your OAuth token (valid for 1 year):\n\n${cleanToken}Storethistokensecurely.Youwon\'tbeabletoseeitagain.\n';

      final extracted = BuiltinLinux.extractClaudeToken(gluedPty);
      expect(extracted, cleanToken);
      expect(extracted, isNot(contains('Store')));

      final sanitized = BuiltinLinux.sanitizeClaudeToken('${cleanToken}Storethistokensecurely');
      expect(sanitized, cleanToken);

      final directMatch = BuiltinLinux.claudeTokenPattern.firstMatch('token: $cleanToken\n');
      expect(directMatch?.group(0), cleanToken);
    });
  });

  group('Phase 2 — Unified HES Core BrainAction types & instant parser', () {
    test('BrainAction.types includes generate_image, diagnose_self, and mcp_tool', () {
      expect(BrainAction.types, containsAll(['generate_image', 'diagnose_self', 'mcp_tool']));
    });

    test('InstantParser recognizes flashlight and self-diagnostics offline', () {
      final torch = InstantParser.parse('turn on the flashlight');
      expect(torch, isNotNull);
      expect(torch!.actions.single.type, 'set_phone_setting');
      expect(torch.actions.single.args['setting'], 'flashlight');
      expect(torch.actions.single.args['value'], 'on');

      final diag = InstantParser.parse('run self diagnostics');
      expect(diag, isNotNull);
      expect(diag!.actions.single.type, 'diagnose_self');
    });
  });

  group('Phase 3 — 3D Max-Graphics Runtime & Multiplayer Permissions', () {
    test('AddonPerms supports multiplayer (hesPeer) detection, grant/revoke, and rate limits', () {
      expect(AddonPerms.all.containsKey('multiplayer'), isTrue);
      expect(AddonPerms.norm('p2p'), 'multiplayer');
      expect(AddonPerms.norm('bluetooth'), 'multiplayer');
      expect(AddonPerms.norm('wifi_direct'), 'multiplayer');
      expect(AddonPerms.norm('lan'), 'multiplayer');

      const html = '<script>hesPeer.host("Neon Racer", function(r){});</script>';
      expect(AddonPerms.detect(html), contains('multiplayer'));

      final addon = <String, dynamic>{
        'id': 'racer_3d',
        'name': 'Neon Racer',
        'perms': AddonPerms.declared(['p2p'], html: html),
      };
      expect(AddonPerms.status(addon, 'multiplayer'), 'ask');
      AddonPerms.decide(addon, 'multiplayer', allow: true, at: 1000);
      expect(AddonPerms.status(addon, 'multiplayer'), 'granted');

      final ext = <String, dynamic>{};
      final gate = AddonGate(() => ext, now: () => 10_000);
      expect(gate.take(addon, 'multiplayer'), isNull);

      AddonPerms.decide(addon, 'multiplayer', allow: false, at: 2000);
      expect(AddonPerms.status(addon, 'multiplayer'), 'denied');
    });

    test('AddonBuilder accepts 512 KB HTML and recognizes THREE/HESGFX without false network warnings', () {
      expect(Addons.maxHtmlBytes, 512 * 1024);
      expect(Addons.maxStoreBytes, 1024 * 1024);

      final pad = ' ' * (360 * 1024); // > old 240 KB cap, well under new 512 KB cap
      final html = '<!DOCTYPE html><html><head></head><body><script>'
          'var s = HESGFX.createScene(); var m = new THREE.Mesh(); /*$pad*/'
          '</script></body></html>';
      final probs = AddonBuilder.problems(html);
      expect(probs, isEmpty);
      expect(AddonBuilder.fatal(probs), isFalse);
      expect(AddonScreen.needs3dRuntime(null, html), isTrue);
    });
  });

  group('Phase 1.6 — AutoMode pre-flight failure does not burn cooldown', () {
    test('failed pre-flight action (ok: false) leaves cooldown & hourly quota untouched', () {
      final ext = <String, dynamic>{};
      final am = AutoMode(ext)
        ..setOn('post', true)
        ..setOn('send', true);
      const t0 = 1_700_000_000_000;

      // Record multiple pre-flight failures (e.g., Accessibility off or share rejected)
      for (var i = 0; i < 5; i++) {
        am.record('post', now: t0 + i * 500, auto: true, app: 'instagram', target: 'photo', result: 'failed pre-flight', ok: false);
        am.record('send', now: t0 + i * 500, auto: true, app: 'whatsapp', target: 'Mom', result: 'failed pre-flight', ok: false);
      }

      // Immediately retrying must NOT wait on cooldown or hit hourly limits
      final postCheck = am.check('post', now: t0 + 3000);
      expect(postCheck.auto, isTrue);
      expect(postCheck.waitMs, 0);
      final sendCheck = am.check('send', now: t0 + 3000);
      expect(sendCheck.auto, isTrue);
      expect(sendCheck.waitMs, 0);

      // A successful action DOES enforce pacing cooldown
      am.record('send', now: t0 + 4000, auto: true, app: 'whatsapp', target: 'Mom', result: 'Sent.', ok: true);
      expect(am.check('send', now: t0 + 5000).waitMs, greaterThan(0));
      am.record('post', now: t0 + 4000, auto: true, app: 'instagram', target: 'photo', result: 'Posted.', ok: true);
      expect(am.check('post', now: t0 + 5000).auto, isFalse);
    });
  });

  group('Phase 5 — SelfDebugger secret redaction & Offline Graphic Forge', () {
    test('SelfDebugger redacts sk-ant-*, sk-*, Bearer, hes_*, AIza*, and env secrets', () {
      const leaky = 'Auth failed: sk-ant-oat01-SECRETTOKEN1234567890 '
          'and sk-proj-9999999999999999 '
          'Header: Bearer eyJhbGciOiJIUzI1NiJ9.secret '
          'Token: hes_1234567890abcdef '
          'Key: AIzaSyDummySecretKey1234567890 '
          'CLAUDE_CODE_OAUTH_TOKEN=sk-ant-raw123456';

      final scrubbed = SelfDebugger.redact(leaky);
      expect(scrubbed, isNot(contains('SECRETTOKEN1234567890')));
      expect(scrubbed, isNot(contains('9999999999999999')));
      expect(scrubbed, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
      expect(scrubbed, isNot(contains('hes_1234567890abcdef')));
      expect(scrubbed, isNot(contains('AIzaSyDummySecretKey')));
      expect(scrubbed, contains('***REDACTED***'));

      final ext = <String, dynamic>{};
      SelfDebugger.instance
        ..clear()
        ..attach(ext)
        ..record('test', leaky);
      expect(SelfDebugger.instance.entries.first['message'], isNot(contains('SECRETTOKEN1234567890')));
      expect(jsonEncode(ext['errorVault']), isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
      SelfDebugger.instance.clear();
    });

    test('ImageGenerator.forgeOfflinePoster produces a valid PNG offline with zero network/keys', () {
      final png = ImageGenerator.forgeOfflinePoster('Solo Leveling Shadow Monarch Poster', style: 'manhwa');
      expect(png.length, greaterThan(1000));
      // PNG magic header: 89 50 4E 47 0D 0A 1A 0A
      expect(png.sublist(0, 8), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    });
  });

  group('Phase 1.5 & 1.6 — UI Regression Widgets (HudHeader & HesShell routing)', () {
    testWidgets('HudHeader gives long titles far more than 50% width without premature truncation', (t) async {
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: HudHeader('ACTIVE TELEMETRY & BIOMETRICS'),
          ),
        ),
      ));
      final textBox = t.getSize(find.text('ACTIVE TELEMETRY & BIOMETRICS'));
      expect(textBox.width, greaterThan(200));
      expect(t.takeException(), isNull);
    });

    testWidgets('HesShell routes coreOrbTap, sharedInput, and coreOrbOcr to tab index 2 (CORE)', (t) async {
      Get.testMode = true;
      SharedPreferences.setMockInitialValues({});
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.assimilis.hes/system'),
        (call) async => call.method == 'launchedAsHome' ? false : null,
      );
      addTearDown(() {
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.assimilis.hes/system'), null);
        Get.reset();
      });

      final hes = HesController();
      final s = HesEngine.newPlayer(name: 'Tester', paths: [MaxPath.mindmax]);
      s.profile.onboarded = true;
      hes.state = s;
      Get.put(hes);

      t.view.physicalSize = const Size(1080, 2340);
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);

      await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: const HesShell()));
      await t.pump(const Duration(milliseconds: 50));

      IndexedStack stack() => t.widget<IndexedStack>(find.byType(IndexedStack));
      expect(stack().index, 0);

      Future<void> emitNative(String method) async {
        final data = const StandardMethodCodec().encodeMethodCall(MethodCall(method));
        await t.binding.defaultBinaryMessenger.handlePlatformMessage('com.assimilis.hes/system', data, (_) {});
        await t.pump(const Duration(milliseconds: 50));
      }

      await emitNative('coreOrbTap');
      expect(stack().index, 2);

      // Tap back to STATUS (index 0)
      await t.tap(find.text('STATUS'));
      await t.pump(const Duration(milliseconds: 50));
      expect(stack().index, 0);

      await emitNative('sharedInput');
      expect(stack().index, 2);

      await t.tap(find.text('STATUS'));
      await t.pump(const Duration(milliseconds: 50));
      expect(stack().index, 0);

      await emitNative('coreOrbOcr');
      expect(stack().index, 2);
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    });
  });
}
