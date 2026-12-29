// Diagrams HES draws by itself, and messages sent while an answer is still being written.
import 'dart:async';
import 'dart:ui' as ui;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/skills.dart';
import 'package:hes/hes/engine/diagram.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/engine/plan.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/ui/diagram_view.dart';
import 'package:hes/hes/ui/hes_ui.dart';

bool crosses(Offset a, Offset b, Rect r) {
  final box = r.deflate(1);
  return Rect.fromPoints(a, b).inflate(.01).overlaps(box); // lines are only level or upright
}

void sound(DiagramSpec s, int across) {
  final l = DiagramLayout(s, across: across);
  final all = l.place.values.toList();
  for (var i = 0; i < all.length; i++) {
    expect(Offset.zero & l.size, predicate<Rect>((r) => r.contains(all[i].topLeft) && r.contains(all[i].bottomRight)));
    for (var j = i + 1; j < all.length; j++) {
      expect(all[i].overlaps(all[j]), isFalse);
    }
  }
  for (final (a, pts) in l.lines) {
    for (var i = 1; i < pts.length; i++) {
      for (final r in all) {
        expect(crosses(pts[i - 1], pts[i], r), isFalse, reason: '${a.from} to ${a.to} runs through a box');
      }
    }
  }
}

void main() {
  test('boxes never overlap and lines never cross a box: long, wide, looping and skipping diagrams', () {
    final big = {
      'title': 'Big',
      'boxes': [for (var i = 0; i < 14; i++) {'id': 'b$i', 'title': 'Box number $i with a longer name', 'items': [for (var k = 0; k < i % 4; k++) ['row $k', '$k%']]}],
      'arrows': [for (var i = 1; i < 14; i++) ['b${i ~/ 3}', 'b$i'], ['b0', 'b13'], ['b13', 'b0', 'again'], ['b4', 'b5'], ['b9', 'b2']],
    };
    for (final n in [2, 3, 4]) {
      sound(DiagramSpec.from(big)!, n);
      sound(DiagramSpec.from({'boxes': ['a', 'b', 'c', 'd', 'e'], 'arrows': [['a', 'c'], ['c', 'a']]})!, n);
    }
  });

  test('what a model gets wrong is dropped, not thrown', () {
    expect(DiagramSpec.from({'template': 'diagram'}), isNull);
    final s = DiagramSpec.from({'boxes': [{'title': 'One'}, {'title': 'One'}, 7, null, {'id': 'x', 'title': 'Two', 'items': [1, ['a'], {'label': 'b', 'value': 2}]}], 'arrows': [['One', 'Two'], ['One', 'nowhere'], 'junk', ['x', 'x']]})!;
    expect(s.boxes.map((b) => b.title), ['One', '7', 'Two']);
    expect(s.arrows.length, 1);
    expect(s.arrows.single.to, 'x');
  });

  test('Mermaid flowcharts become the same diagram; other Mermaid stays as text', () {
    final s = DiagramSpec.mermaid('flowchart TD\n  A["Wake up (5:00)"] -->|then| B{Gym day?}\n  B -- yes --> C([Gym])\n  B -->|no| D[Study]\n  C & D --> E((Breakfast))\n  style A fill:#fff')!;
    expect({for (final b in s.boxes) b.id: b.title}, {'A': 'Wake up (5:00)', 'B': 'Gym day?', 'C': 'Gym', 'D': 'Study', 'E': 'Breakfast'});
    expect([for (final a in s.arrows) '${a.from}>${a.to}:${a.label}'], ['A>B:then', 'B>C:yes', 'B>D:no', 'C>E:', 'D>E:']);
    final (text, cards) = DiagramSpec.lift('Here it is.\n```mermaid\ngraph LR\nA-->B-->C\n```\nDone.');
    expect(text, 'Here it is.\n\nDone.');
    expect(DiagramSpec.from(cards.single)!.arrows.length, 2);
    expect(DiagramSpec.lift('```mermaid\npie\n"a": 3\n```').$2, isEmpty);
  });

  group('with a player', () {
    late HesController hes;
    setUp(() {
      Get.testMode = true;
      hes = HesController();
      hes.state = HesEngine.newPlayer(name: 'Player One');
      hes.state.settings.voiceOn = false;
      Get.put(hes);
      final p = Plan(hes.e)..importMap(Plan.starter());
      for (final (i, n) in ['Python', 'Networks', 'Cybersecurity', 'Drawing', 'Comics', 'Selling'].indexed) {
        hes.e.addSkill(n, StatId.INT);
        p.setSkillPlan(hes.state.skills.last.id, {'group': i < 3 ? 'AI Security Engineer (computer science)' : i < 5 ? 'Mural and Comic Artist (art)' : 'Founder (general)', 'share': 11.3 - i});
      }
      p.saveSeason('Semester 2', '2027-01-18', '2027-04-09', {'1': p.modes.last.id});
    });
    tearDown(Get.reset);

    test('the plan is drawn from the plan, without a model', () async {
      for (final t in ['show me my whole plan skill and etc in a diagram format', 'draw my skills', 'map of my timetable']) {
        expect(DiagramSpec.asksForPlan(t), isTrue, reason: t);
      }
      for (final t in ['draw a plan for a house', 'what is my plan today', 'diagram of how rain works']) {
        expect(DiagramSpec.asksForPlan(t), isFalse, reason: t);
      }
      final said = await hes.send('show me my plan in a diagram');
      expect(said!.cards.length, 2);
      for (final c in said.cards) {
        sound(DiagramSpec.from(c)!, 2);
        sound(DiagramSpec.from(c)!, 3);
      }
      expect(DiagramSpec.from(said.cards.first)!.words, contains('Python 11.3%'));
      expect(DiagramSpec.from(said.cards.last)!.words, contains('Semester 2'));
    });

    test('a diagram request brings the diagram skill', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      expect(BrainSkill.files, contains('diagram'));
      expect(File('assets/skills/diagram.md').readAsStringSync(), contains('"template":"diagram"'));
    });

    testWidgets('it renders in the chat and full screen', (t) async {
      t.view.physicalSize = const Size(1080, 2340);
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);
      final key = GlobalKey();
      final cards = DiagramSpec.plan(Plan(hes.e));
      await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: Scaffold(body: SingleChildScrollView(child: RepaintBoundary(key: key, child: Column(children: [for (final c in cards) DiagramCard(c)]))))));
      await t.pump();
      expect(t.takeException(), isNull);
      if (Platform.environment['SHOT'] case final out?) {
        await t.runAsync(() async {
          final img = await (key.currentContext!.findRenderObject() as RenderRepaintBoundary).toImage(pixelRatio: 2);
          File(out).writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
        });
      }
      await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: DiagramPage(DiagramSpec.from(cards.first)!)));
      await t.pump();
      expect(t.takeException(), isNull);
    });
  });

  test('messages sent while HES answers wait their turn, can be taken back, and STOP frees the line', () async {
    Get.testMode = true;
    final hes = HesController()..state = HesEngine.newPlayer(name: 'P');
    hes.state.settings.voiceOn = false;
    Get.put(hes);
    addTearDown(Get.reset);
    final asked = <String>[], gates = <Completer<void>>[];
    hes.thinkOverride = (t, history) async {
      asked.add('$t|${history.map((h) => h['content']).join(',')}');
      final g = Completer<void>();
      gates.add(g);
      await g.future;
      return 'answer to $t';
    };
    final a = hes.send('hi'), b = hes.send('and another thing'), c = hes.send('never mind this');
    await pumpEventQueue();
    expect(asked, ['hi|']);
    expect(hes.chat.map((x) => x.text), ['hi', 'and another thing', 'never mind this']);
    expect(hes.waiting.length, 2);
    hes.takeBack(hes.waiting.last);
    gates[0].complete();
    expect((await a)!.text, 'answer to hi');
    await pumpEventQueue();
    expect(asked.last, 'and another thing|hi,answer to hi');
    expect(hes.busy.value, isTrue);
    final d = hes.send('after the stop');
    expect(hes.stopAnswer(), isTrue);
    expect((await b)!.text, 'Stopped.');
    expect(await c, isNull);
    await pumpEventQueue();
    expect(asked.last, startsWith('after the stop|'));
    gates.last.complete();
    expect((await d)!.text, 'answer to after the stop');
    expect(hes.busy.value, isFalse);
    expect(hes.waiting, isEmpty);
    expect(hes.stopAnswer(), isFalse);
  });
}
