// Chat objects: the brain may answer with a live HTML object card; skills teach it how.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/skills.dart';
import 'package:hes/hes/ui/addon_view.dart';

void main() {
  test('an object card survives parsing', () {
    final r = BrainResult.parse('{"reply":"Here.","cards":[{"template":"object","title":"Views","html":"<svg></svg>","data":{"a":1}}]}', 'api',
        (s) => (jsonDecode(s) as Map).cast<String, dynamic>());
    expect(r.cards.single['template'], 'object');
    expect(r.cards.single['html'], '<svg></svg>');
  });

  test('an oversized object shows a note instead of the page', () {
    final a = ChatObjectView.asAddon({'template': 'object', 'title': 'Big', 'html': 'x' * (ChatObjectView.maxHtml + 1)});
    expect('${a['html']}', contains('too big'));
  });

  test('the new skills ship and are listed', () {
    expect(BrainSkill.files, containsAll(['social_media', 'chat_objects']));
    expect(BrainSkill.cardSpec, contains('"object"'));
  });
}
