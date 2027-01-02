import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/brain/action_guide.dart';
import 'package:hes/hes/engine/money.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/native/hes_native.dart';
import 'package:hes/hes/sync/snapshot.dart';
import 'package:hes/hes/ui/hes_ui.dart';
import 'package:hes/hes/ui/money_view.dart';
import 'package:hes/hes/ui/self_pages.dart';

void main() {
  final now = DateTime(2026, 12, 20, 12);
  final t0 = now.millisecondsSinceEpoch;
  Map<String, dynamic>? read(String body, {String from = 'NCB', String src = 'bank', String subject = ''}) => Money.read(from: from, subject: subject, body: body, src: src, at: t0);
  Money made() => Money({}, now);
  Map<String, dynamic> tx(double amt, {int ago = 0, String who = 'KFC', String cat = 'food', String cur = 'JMD', String src = 'bank', bool income = false}) =>
      {'at': t0 - ago * 86400000, 'amt': amt, 'cur': cur, 'who': who, 'cat': cat, 'src': src, if (income) 'in': true};

  test('bank alerts become numbers', () {
    final a = read(r'Your card ending 1234 was used for a purchase of J$2,450.00 at HI-LO FOOD STORES on 20/12/2026. Available balance J$18,300.10');
    expect((a!['amt'], a['cur'], a['who'], a['cat'], a['in']), (2450.0, 'JMD', 'HI-LO FOOD STORES', 'groceries', null));
    final b = read(r'JMD 45,000.00 has been credited to your account from HES LTD. Balance: JMD 50,120.00');
    expect((b!['amt'], b['in'], b['who']), (45000.0, true, 'HES LTD'));
    final c = read(r'Available balance is $9,000.00. You have withdrawn $5,000.00 from ATM Half Way Tree');
    expect((c!['amt'], c['cat'], c['cur']), (5000.0, 'cash', 'JMD'));
  });

  test('receipts in email', () {
    final a = read(r'Thanks for your purchase. Subtotal $18.00 Tax $2.00 Total $20.00', from: 'Anthropic <x@example.com>', src: 'gmail', subject: 'Your receipt from Anthropic');
    expect((a!['amt'], a['cur'], a['who'], a['cat']), (20.0, 'USD', 'Anthropic', 'tools'));
    expect(read(r'We received your payment of $6,200.00. Thank you.', from: 'JPS', src: 'gmail')!['in'], isNull);
    expect(read(r'Refund: you received US$12.50 from Shein', from: 'PayPal', src: 'gmail')!['in'], true);
  });

  test('what is not a payment is left alone', () {
    for (final x in [
      r'Your one-time code is 443122 for a purchase of $2,000',
      r'Your payment of $2,000 was declined',
      r'Your plan will be charged $20.00 on Dec 28',
      r'Congratulations! You won $500,000. Payment to you is ready',
      r'Your available balance is J$5,000.00',
      r'Your bill of J$8,000 is due on 28/12. Payment to JPS',
      'You paid attention in class',
    ]) {
      expect(read(x), isNull, reason: x);
    }
  });

  test('one payment seen twice is one payment', () {
    final m = made();
    expect(m.add(tx(3140, who: 'NCB', cat: 'other'), key: 'n1'), isNotNull);
    expect(m.add(tx(3140, who: 'NCB', cat: 'other'), key: 'n1'), isNull); // the same alert read again
    expect(m.add(tx(3140, who: 'Netflix', cat: 'fun', src: 'gmail'), key: 'g1'), isNull); // the shop's email
    expect((m.all.single.who, m.all.single.cat), ('Netflix', 'fun'));
    expect(m.add(tx(3140, who: 'Netflix', src: 'gmail'), key: 'g2'), isNotNull); // a second, real one
    m
      ..add(tx(500), key: 'k1')
      ..add(tx(500), key: 'k2'); // two real lunches from the same bank
    expect(m.all.length, 4);
  });

  test('budgets, speed and "can I afford it"', () {
    final m = made()..budget('food', 10000);
    for (var i = 0; i < 9; i++) {
      m.add(tx(1000, ago: i), key: 'f$i');
    }
    expect(m.runsOut('food'), 23);
    expect(m.report(), contains(r'food: J$9,000 of J$10,000, gone by the 23. at this speed'));
    expect(m.afford(600, 'JMD'), allOf(startsWith('You can'), contains(r'After it: J$400')));
    expect(m.afford(4000, 'JMD'), startsWith('Not from this month.'));
    expect(m.afford(10, 'USD'), contains('what one USD is worth'));
    m.rate('usd', 150);
    expect(m.afford(1, 'USD'), startsWith('Yes.'));
    expect(made().afford(5, 'JMD'), contains('no budget'));
  });

  test('money in another currency is never converted with a made-up rate', () {
    final m = made()..add(tx(20, cur: 'USD', who: 'Claude', cat: 'tools'), key: 'x');
    expect(m.totals(m.month()).out, 0);
    expect(m.report(), contains(r'Also US$20. Tell me the rate'));
    m.rate('USD', 158);
    expect(m.totals(m.month()).out, 3160);
  });

  test('subscriptions are found, lunch is not one', () {
    final m = made();
    for (final d in [60, 30, 0]) {
      m
        ..add(tx(1500, ago: d + 1, who: 'Netflix', cat: 'fun'), key: 'n$d')
        ..add(tx(1500, ago: d + 1, who: 'KFC'), key: 'k$d');
    }
    expect(m.subs.single.who, 'Netflix');
    expect(m.subs.single.next.month, 1);
  });

  test('odd payments are noticed', () {
    final m = made();
    for (var i = 1; i < 16; i++) {
      m.add(tx(800.0 + i, ago: i), key: 'a$i');
    }
    expect(m.odd(m.add(tx(900), key: 'b')!), '');
    expect(m.odd(m.add(tx(900), key: 'c')!), contains('twice'));
    expect(m.odd(m.add(tx(9000, who: 'Mall'), key: 'd')!), contains('much more'));
  });

  test('teaching a shop its kind works back and forward', () {
    final m = made()
      ..add(tx(700, who: 'Miss Pat', cat: 'other', ago: 2), key: '1')
      ..add(tx(700, who: 'Miss Pat', cat: 'other', ago: 1), key: '2');
    m.teach(m.all.first.id, 'food');
    expect(m.all.map((x) => x.cat), everyElement('food'));
    expect(m.add(tx(700, who: 'miss pat', cat: 'other'), key: '3')!.cat, 'food');
  });

  test('an old money add-on comes over once', () {
    final m = made();
    final addon = {'id': 'x', 'name': 'Budget', 'fields': [{'key': 'amount', 'label': 'Amount', 'type': 'number', 'unit': 'JMD'}, {'key': 'what', 'label': 'What', 'type': 'text'}],
      'entries': [{'at': t0, 'v': {'amount': 450, 'what': 'patty'}}, {'at': t0 - 5, 'v': {'amount': 0}}]};
    expect((m.fromAddon(addon), m.fromAddon(addon)), (1, 0));
    expect(m.all.single.cat, 'food');
    expect(m.fromAddon({'id': 'y', 'name': 'Push-ups', 'fields': [{'key': 'amount', 'label': 'Amount', 'type': 'number'}], 'entries': [{'at': t0, 'v': {'amount': 20}}]}), 0);
  });

  test('money never leaves the phone, and the AI gets totals only', () {
    final m = made()..add(tx(900, who: 'Secret Shop'), key: 'z');
    m
      ..budget('food', 5)
      ..rate('USD', 1)
      ..teach(m.all.single.id, 'food');
    expect(HesSnapshot.shareableExt(m.ext), isEmpty);
    expect(m.brief(), allOf(contains(r'J$900'), isNot(contains('Secret Shop'))));
  });

  group('in the app', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late HesController hes;
    setUp(() {
      hes = Get.put(HesController()..state = HesEngine.newPlayer());
    });
    tearDown(Get.reset);

    test('HES keeps what you tell it and answers from it', () async {
      Future<String?> go(Map<String, dynamic> a) => hes.run(BrainAction('money', a));
      expect(await go({'amount': '1,200', 'who': 'lunch at Juici', 'do': 'add'}), contains(r'J$1,200, lunch at Juici (food)'));
      expect(await go({'do': 'budget', 'cat': 'food', 'amount': 1000}), contains('food'));
      expect(await go({'do': 'report'}), contains('over'));
      expect(await go({'do': 'kind', 'who': 'juici', 'cat': 'fun'}), contains('is fun'));
      expect(await go({'do': 'remove', 'who': 'juici'}), startsWith('Removed'));
      expect(await go({'do': 'remove'}), 'Which payment?');
    });

    testWidgets('the money page opens with a month on it', (t) async {
      t.view.physicalSize = const Size(1080, 5000);
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);
      hes.money
        ..budget('all', 50000)
        ..budget('food', 900)
        ..add({...tx(950), 'at': DateTime.now().millisecondsSinceEpoch}, key: 'q')
        ..add({...tx(12, cur: 'USD', cat: 'tools'), 'at': DateTime.now().millisecondsSinceEpoch}, key: 'w');
      await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: const MoneyView()));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.textContaining('over'), findsWidgets);
    });

    testWidgets('the vault asks for a screen lock, and agents cannot see it', (t) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.assimilis.hes/system'), (c) async => null);
      await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: const VaultView()));
      await t.pump();
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.textContaining('has no screen lock'), findsOneWidget);
      expect(SelfView.protectedPages, contains(VaultView));
    });

    test('no answer from the vault is never taken for done, and the AI side only sees names', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      String? reply;
      const ch = MethodChannel('com.assimilis.hes/system');
      final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      m.setMockMethodCallHandler(ch, (c) async => switch (c.method) {
            'vaultState' => {'lock': true, 'items': jsonEncode([{'id': 'v1', 'name': 'My Visa', 'kind': 'card', 'fields': ['number', 'expiry']}])},
            'vaultFill' => reply,
            _ => null,
          });
      addTearDown(() => m.setMockMethodCallHandler(ch, null));
      expect(await hes.run(const BrainAction('vault', {'do': 'list'})), '• My Visa (number, expiry)');
      expect(await HesNative.vaultFill('v1', 'number', 1, 1), 'The vault did not answer.');
      reply = 'You did not unlock the vault.';
      expect(await HesNative.vaultFill('v1', 'number', 1, 1), reply);
      reply = 'ok';
      expect(await HesNative.vaultFill('v1', 'number', 1, 1), isNull);
    });

    test('private things are saved in their own file and come back', () async {
      final dir = Directory.systemTemp.createTempSync('hesmoney');
      addTearDown(() => dir.deleteSync(recursive: true));
      const ch = MethodChannel('plugins.flutter.io/path_provider');
      final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      m.setMockMethodCallHandler(ch, (c) async => dir.path);
      addTearDown(() => m.setMockMethodCallHandler(ch, null));
      hes.debugFile(File('${dir.path}/hes_state.json'));
      hes.money.add(tx(77, who: 'Shop'), key: 'a');
      hes.state.ext['soulBody'] = {'kg': 70};
      hes.state.ext['open'] = 1;
      await hes.saveNow();
      final open = File('${dir.path}/hes_state.json').readAsStringSync();
      expect(open, allOf(contains('"open":1'), isNot(contains('Shop')), isNot(contains('soulBody'))));
      final back = await HesController.readState(File('${dir.path}/hes_state.json'), File('${dir.path}/hes_private.json'));
      expect((back.ext['money'] as List).single['who'], 'Shop');
      expect(back.ext['soulBody'], {'kg': 70});
      // An old state file, from before the split, still opens whole.
      File('${dir.path}/hes_private.json').deleteSync();
      File('${dir.path}/hes_state.json').writeAsStringSync(jsonEncode(hes.state.toJson()));
      expect((await HesController.readState(File('${dir.path}/hes_state.json'), File('${dir.path}/hes_private.json'))).ext['money'], isNotEmpty);
    });
  });

  test('this week also counts what was spent before the month began', () {
    final now = DateTime(2027, 1, 2, 12);
    Map<String, dynamic> t(DateTime at, num amt) => {'id': '$at', 'at': at.millisecondsSinceEpoch, 'amt': amt, 'cur': 'JMD', 'who': 'Lunch', 'cat': 'food', 'src': 'you'};
    final m = Money({'money': [t(DateTime(2026, 12, 20), 900), t(DateTime(2026, 12, 29), 500), t(DateTime(2027, 1, 2, 11), 1200)]}, now);
    expect(m.lately(7), contains(r'Out J$1,700 in the last 7 days'));
    expect(m.lately(1), contains(r'Out J$1,200 today'));
    expect(Money({}, now).lately(7), 'I have no money movements in the last 7 days.');
    expect(ActionGuide.text, contains('"months":1 = LAST month'));
  });
}
