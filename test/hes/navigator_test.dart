// The ARTEMIS techniques in HES's phone agent: index targeting, the target check before a tap, and the step ledger.
import 'package:flutter_test/flutter_test.dart';
import 'package:hes/phone_agent/services/navigator.dart';

Map<String, dynamic> node(int i, String text, int l, int t, int r, int b, {String desc = '', String id = '', bool click = true}) => {
      'index': i,
      'text': text,
      'contentDescription': desc,
      'viewId': id,
      'className': 'android.widget.Button',
      'isClickable': click,
      'bounds': {'left': l, 'top': t, 'right': r, 'bottom': b},
    };

void main() {
  final send = UiElement.fromNode(node(4, 'Send', 900, 2000, 1060, 2100, id: 'com.whatsapp:id/send'));

  test('fuzzy text: typos and partial labels still match, tiny fragments do not', () {
    expect(textSimilarity('Sned', 'Send'), greaterThan(0.4));
    expect(textSimilarity('search', 'Search YouTube'), greaterThanOrEqualTo(0.85));
    expect(textSimilarity('ok', 'Book now'), lessThan(0.6));
    final s = ScreenIndex.fromNodes([node(1, 'Search YouTube', 0, 0, 800, 100), node(2, 'Library', 0, 2200, 200, 2300)]);
    expect(s.find('search')!.index, 1);
    expect(s.find('zzz'), isNull);
  });

  test('hit test picks the smallest interactive element under the point', () {
    final s = ScreenIndex.fromNodes([
      node(1, 'Row', 0, 0, 1080, 300, click: false),
      node(2, 'Like', 40, 100, 140, 200),
    ]);
    expect(s.hitTest(90, 150)!.index, 2);
    expect(s.hitTest(900, 50)!.index, 1);
    expect(s.hitTest(900, 900), isNull);
  });

  test('target still there: tap it as is', () {
    final v = TargetGuard.check(send, ScreenIndex.fromNodes([node(9, 'Send', 900, 2000, 1060, 2100, id: 'com.whatsapp:id/send')]));
    expect(v.check, TargetCheck.ok);
    expect(v.go, isTrue);
  });

  test('target moved (keyboard opened): follow it to its new place', () {
    final v = TargetGuard.check(send, ScreenIndex.fromNodes([node(5, 'Send', 900, 1300, 1060, 1400, id: 'com.whatsapp:id/send')]));
    expect(v.check, TargetCheck.healed);
    expect(v.element!.cy, 1350);
  });

  test('target gone: do not tap blindly', () {
    final v = TargetGuard.check(send, ScreenIndex.fromNodes([node(1, 'Chats', 0, 100, 300, 200, id: 'com.whatsapp:id/tab')]));
    expect(v.check, TargetCheck.disappeared);
    expect(v.go, isFalse);
  });

  test('target covered by a dialog: say what covers it', () {
    final like = UiElement.fromNode(node(3, 'Like', 100, 1000, 500, 1200));
    final v = TargetGuard.check(
        like,
        ScreenIndex.fromNodes([
          node(3, 'Like', 100, 1000, 500, 1200),
          node(8, 'Allow notifications?', 200, 1050, 400, 1150),
        ]));
    expect(v.check, TargetCheck.occupied);
    expect(v.reason, contains('Allow notifications'));
  });

  test('the ledger keeps short lines, marks failures and drops the oldest', () {
    final l = StepLedger(keep: 3);
    for (var i = 0; i < 5; i++) {
      l.add(i, 'tap', 'Tapped [${i + 1}] "Item"', ok: i != 4);
    }
    final r = l.render();
    expect(r, contains('2 earlier steps not shown'));
    expect(r, contains('5. tap: Tapped [5] "Item" ✗'));
    expect(r, isNot(contains('1. tap')));
  });
}
