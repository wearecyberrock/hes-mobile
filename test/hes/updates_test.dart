import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/engine/addons.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/sync/hes_update.dart';

Map<String, dynamic> _rel(String tag, {bool draft = false, String name = 'hes-mobile-N-arm64.apk', String? url}) => {
      'tag_name': tag,
      'draft': draft,
      'prerelease': false,
      'published_at': '2026-12-05T13:00:00Z',
      'body': 'notes',
      'assets': [
        {'name': name, 'size': 123, 'browser_download_url': url ?? 'https://github.com/wearecyberrock/hes-mobile/releases/download/$tag/$name'},
      ],
    };

void main() {
  test('the newest build-N release with an APK from this repo wins', () {
    final r = HesUpdater.pick([
      _rel('build-18'),
      _rel('build-25', draft: true),
      _rel('v9.9.9'),
      _rel('build-21'),
      _rel('build-30', url: 'https://evil.example/hes.apk'),
      _rel('build-22', name: 'notes.txt'),
    ])!;
    expect(r.build, 21);
    expect(r.versionCode, 1021);
    expect(HesUpdater.isNewer(r, 400), isTrue); // every pre-updater install was versionCode 400
    expect(HesUpdater.isNewer(r, 1021), isFalse);
    expect(HesUpdater.pick(const []), isNull);
  });

  test('a backup restores the whole System, and other files are refused', () {
    final clock = FixedClock(DateTime(2026, 12, 5, 13));
    final s = HesEngine.newPlayer(name: 'Jin', clock: clock);
    final e = HesEngine(s, clock: clock);
    e.gain(kind: 'test', summary: 'test', xp: 500);
    Addons(e).forge({'name': 'Sugar', 'fields': [{'key': 'g', 'kind': 'number'}]});
    final text = HesController.backupJson(s, DateTime(2026, 12, 5));
    final back = HesController.parseBackup(text);
    expect(back.profile.name, 'Jin');
    expect(back.xpTotal, s.xpTotal);
    expect(back.addons.single['name'], 'Sugar');
    expect(HesController.parseBackup(jsonEncode(s.toJson())).profile.name, 'Jin'); // a bare hes_state.json works too
    expect(() => HesController.parseBackup('{"hello":1}'), throwsFormatException);
    expect(() => HesController.parseBackup('not json'), throwsFormatException);
  });
}
