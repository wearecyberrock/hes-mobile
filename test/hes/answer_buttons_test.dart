// A question from HES shows its likely answers as buttons, and one tap answers it.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/action_guide.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/ui/core_tab.dart';
import 'package:hes/hes/ui/core_view.dart';
import 'package:hes/hes/ui/quiz_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

BrainResult read(Map<String, dynamic> j) => BrainResult.parse(jsonEncode(j), 'api', (s) => jsonDecode(s) as Map<String, dynamic>);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(Get.reset);

  test('the answers are read, cleaned and kept with the message', () {
    final r = read({'reply': 'Sam Brown or Sam Green?', 'answers': ['Sam Brown', ' Sam\nGreen ', 'Sam Brown', '', {'x': 1}, 'x' * 90, 3, 'a', 'b']});
    expect(r.cards.single, {'template': 'answers', 'items': ['Sam Brown', 'Sam Green', '3', 'a']});
    expect(ChatLine.fromJson(ChatLine(false, r.reply, cards: r.cards).toJson()).cards, r.cards);
    expect(read({'reply': 'Done.', 'answers': 'yes'}).cards, isEmpty);
    expect(read({'answers': ['A', 'B']}).reply, 'Which one?');
    expect(ActionGuide.text.contains('"answers"') && ActionGuide.compact.contains('"answers"'), isTrue);
  });

  testWidgets('one tap answers, and the buttons go when something was said after them', (t) async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    final hes = HesController()..state = HesEngine.newPlayer(name: 'Player One');
    hes.state.profile.onboarded = true;
    hes.state.settings.voiceOn = false;
    Get.put(hes);
    final heard = <String>[];
    hes.thinkOverride = (x, _) async {
      heard.add(x);
      return 'Calling Sam Green.';
    };
    hes.chat.addAll([ChatLine(true, 'call sam'), ChatLine(false, 'Which Sam?', cards: const [{'template': 'answers', 'items': ['Sam Brown', 'Sam Green']}])]);
    await t.pumpWidget(const GetMaterialApp(home: Scaffold(body: CoreTab(active: false))));
    await t.pump();
    expect(find.text('Sam Brown'), findsOneWidget);
    await t.tap(find.widgetWithText(ActionChip, 'Sam Green'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(heard, ['Sam Green']);
    expect(find.widgetWithText(ActionChip, 'Sam Brown'), findsNothing);
    expect(hes.chat.last.text, contains('Calling Sam Green'));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('the big circle makes room for the chat when the keyboard opens', (t) async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    final hes = HesController()..state = HesEngine.newPlayer(name: 'Player One');
    hes.state.profile.onboarded = true;
    hes.state.settings.voiceOn = false;
    Get.put(hes);
    t.view.physicalSize = const Size(1080, 2408);
    t.view.devicePixelRatio = 2.625;
    addTearDown(t.view.reset);
    await t.pumpWidget(const GetMaterialApp(home: Scaffold(body: CoreTab(active: false))));
    await t.pump();
    expect(find.byType(CoreView), findsOneWidget);
    t.view.viewInsets = const FakeViewPadding(bottom: 920);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(CoreView), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('a quiz is tapped: marked at once, a score at the end, and the brain knows which was the second', (t) async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.put(HesController()..state = HesEngine.newPlayer(name: 'Player One'));
    final card = <String, dynamic>{
      'template': 'quiz',
      'title': 'Plants',
      'items': [
        {'q': 'What gas do plants take in?', 'choices': ['Oxygen', 'Carbon dioxide'], 'right': 'carbon dioxide', 'why': 'They breathe it in through the leaves.'},
        {'q': 'What food do they make?', 'choices': ['Sugar', 'Salt'], 'right': 0},
        {'q': 'Broken: no right answer', 'choices': ['a', 'b'], 'right': 'c'},
      ]
    };
    final asked = <String>[];
    await t.pumpWidget(GetMaterialApp(home: Scaffold(body: SingleChildScrollView(child: QuizCard(card, ask: asked.add)))));
    expect(QuizCard.words(card), allOf(contains('2. What food do they make? (right: Sugar)'), isNot(contains('Broken'))));
    expect(find.textContaining('through the leaves'), findsNothing);
    await t.tap(find.text('Oxygen'));
    await t.pump();
    expect(find.textContaining('through the leaves'), findsOneWidget);
    await t.tap(find.text('Carbon dioxide')); // the first answer counts
    await t.tap(find.text('Sugar'));
    await t.pump();
    expect(find.text('1 of 2 right'), findsOneWidget);
    await t.tap(find.text('Explain what I missed'));
    expect(asked.single, contains('What gas do plants take in?'));
    expect(QuizCard.picked(jsonDecode(jsonEncode(card)) as Map<String, dynamic>), {'0': 'Oxygen', '1': 'Sugar'});
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
}
