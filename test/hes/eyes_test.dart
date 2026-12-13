// The screen agent's "better eyes": thin screens, did-it-change fingerprints, vision positions, the done check.
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/phone_agent/services/screen_eyes.dart';

void main() {
  test('a TikTok video screen with few labels is thin; a chat list is not', () {
    expect(ScreenEyes.isThin('[1] FrameLayout (0,0)\n[2] "Like" (990,1200)\n[3] 12.3K'), isTrue);
    expect(ScreenEyes.isThin(List.generate(12, (i) => '[$i] "Chat with Person $i" (100,${i * 100})').join('\n')), isFalse);
  });

  test('the fingerprint ignores clocks and counters but sees real changes', () {
    const a = 'WhatsApp 10:41\n"Message" field (500,2200)\n"Send" (1000,2200)';
    const b = 'WhatsApp 10:42\n"Message" field (500,2200)\n"Send" (1000,2200)';
    const c = 'WhatsApp 10:42\n"On my way" sent ✓\n"Message" field (500,2200)';
    expect(ScreenEyes.fingerprint(a), ScreenEyes.fingerprint(b));
    expect(ScreenEyes.fingerprint(a), isNot(ScreenEyes.fingerprint(c)));
  });

  test('vision positions in percent become screen pixels for click_at', () {
    final t = ScreenEyes.toPixels('- "Like" heart @ 92%,52%\n- search @ (50%, 6%)\n- off-screen @ 120%,0%', const Size(1080, 2400));
    expect(t, contains('"Like" heart @ (994, 1248)'));
    expect(t, contains('search @ (540, 144)'));
    expect(t, contains('off-screen @ (1080, 0)'));
  });

  test('the done check reads a JSON verdict and treats garbage as "could not check"', () {
    expect(ScreenEyes.parseVerdict('{"done": false, "why": "comment box still has the text"}'), (done: false, why: 'comment box still has the text'));
    expect(ScreenEyes.parseVerdict('sure! {"done":true,"why":"sent"}')!.done, isTrue);
    expect(ScreenEyes.parseVerdict('no idea'), isNull);
  });
}
