import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/engine/act_log.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/sync/snapshot.dart';
import 'package:hes/hes/ui/team_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
  });
  tearDown(Get.reset);

  HesController made() => Get.put(HesController()..state = HesEngine.newPlayer(name: 'Player One'));

  test('it writes what was asked, what HES said and what really changed', () async {
    final hes = made();
    await hes.run(const BrainAction('money', {'do': 'add', 'amount': 1200, 'who': 'Lunch', 'cat': 'food'}), player: 'i spent 1200 on lunch');
    await hes.run(const BrainAction('money', {'do': 'remove', 'who': 'lunch'}), player: 'undo the lunch one');
    final l = ActLog(hes.state.ext).all;
    expect(l.map((x) => x['asked']), ['i spent 1200 on lunch', 'undo the lunch one']);
    expect(ActLog.proofLine(l[0]), contains('Money: added Lunch 1200'));
    expect(ActLog.proofLine(l[1]), contains('Money: removed Lunch 1200'));
    expect(l[1]['said'], contains('Removed'));
  });

  test('when nothing changed it says so, whatever HES said', () async {
    final hes = made();
    await hes.run(const BrainAction('money', {'do': 'remove', 'who': 'a thing that is not there'}), player: 'remove it');
    expect(ActLog.proof(ActLog(hes.state.ext).all.single), 'nothing');
    expect(ActLog.proof({'type': 'open_app', 'changed': const []}), 'phone');
    expect(ActLog.proof({'type': 'read', 'changed': const []}), 'looked');
  });

  test('an agent and an automatic answer are logged too, once each', () async {
    final hes = made();
    await hes.guarded('tools', app: 'toolkit', target: 'agent CLI', text: 'open_app', run: (_) async => 'opened');
    final l = ActLog(hes.state.ext).all;
    expect((l.single['by'], l.single['type'], l.single['said']), ('Agent CLI', 'tools', 'opened'));
    await hes.logged('HES', 'message', const {}, 'x', () => hes.guarded('tools', run: (_) async => 'sent'));
    expect(ActLog(hes.state.ext).all.length, 2);
  });

  test('a reminder says its day in a way that can only mean one day', () {
    final now = DateTime(2027, 1, 2, 12);
    expect(HesController.dayAndTime(DateTime(2027, 1, 2, 14, 5), now), 'today at 14:05');
    expect(HesController.dayAndTime(DateTime(2027, 1, 3, 6), now), 'tomorrow at 06:00');
    expect(HesController.dayAndTime(DateTime(2027, 1, 15, 10), now), 'on Fri 15 Jan at 10:00');
  });

  test('secrets are not written, old ones go, and it never leaves the phone', () {
    final ext = <String, dynamic>{}, log = ActLog(ext);
    for (var i = 0; i < ActLog.max + 5; i++) {
      log.add(type: 'protect', args: {'pin': '4821', 'what': 'pin'}, asked: 'set my pin', said: 'Done', changed: const [], now: i);
    }
    expect(log.all.length, ActLog.max);
    expect('${log.all.last}', isNot(contains('4821')));
    expect(HesSnapshot.phoneOnly, contains('acts'));
  });

  testWidgets('Operations shows it', (t) async {
    final hes = made();
    ActLog(hes.state.ext).add(type: 'money', args: {'do': 'add'}, asked: 'i spent 1200 on lunch', said: 'Out: 1,200', changed: ['Money: added Lunch 1200'], now: DateTime(2027, 1, 2, 11).millisecondsSinceEpoch);
    await t.pumpWidget(const GetMaterialApp(home: TeamView()));
    await t.pump();
    expect(find.text('Really changed: Money: added Lunch 1200'), findsOneWidget);
    expect(find.textContaining('i spent 1200 on lunch'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
}
