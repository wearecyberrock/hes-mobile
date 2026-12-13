// The post queue: Drive "Agentsar Posts" + the "Post queue" Sheet. The laptop posts first; the phone is the backup.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/tools/connectors.dart';
import 'package:hes/hes/tools/post_queue.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 14, 20);

  List<List<Object?>> sheet(List<List<Object?>> rows) => [
        ['File', 'Platforms', 'YouTube title', 'YouTube description', 'TikTok caption', 'Instagram caption', 'Hashtags', 'Post date/time', 'Status', 'Posted links', 'Notes', 'Lock'],
        ...rows,
      ];

  group('reading the Sheet', () {
    test('headers as people type them map to columns; empty rows are skipped', () {
      final p = PostQueue.parse(sheet([
        ['agent-demo.mp4', 'YouTube, TikTok, IG', 'AI agents in 60s', 'desc', 'tt', 'ig', '#ai', '2026-12-14 18:00', 'ready', '', '', ''],
        ['', '', '', '', '', '', '', '', '', '', '', ''],
        ['short2.mp4', 'tiktok'],
      ]));
      expect(p.columns['post_at'], 7);
      expect(p.columns['posted_links'], 9);
      expect(p.rows, hasLength(2));
      expect(p.rows.first.row, 2);
      expect(p.rows.first.platforms, ['youtube', 'tiktok', 'instagram']);
      expect(p.rows.first.postAt, DateTime(2026, 12, 14, 18));
      expect(p.rows.last.row, 4);
      expect(p.rows.last['status'], '', reason: 'short rows read as empty cells');
    });

    test('dates: ISO, day/month/year and Sheets serial numbers', () {
      expect(PostQueue.parseWhen('2026-12-14T18:30'), DateTime(2026, 12, 14, 18, 30));
      expect(PostQueue.parseWhen('14/12/2026 09:05'), DateTime(2026, 12, 14, 9, 5));
      expect(PostQueue.parseWhen('46370.75')!.hour, 18);
      expect(PostQueue.parseWhen(''), isNull);
    });

    test('Composio answers in several shapes all give the rows', () {
      final rows = [
        ['a', 'b']
      ];
      expect(PostQueue.valuesFrom({'valueRanges': [
          {'values': rows}
        ]}), rows);
      expect(PostQueue.valuesFrom(jsonEncode({'values': rows})), rows);
      expect(PostQueue.valuesFrom({'response_data': {'valueRanges': [
            {'values': rows}
          ]}}), rows);
      expect(PostQueue.valuesFrom('nonsense'), isEmpty);
    });
  });

  group('who posts what', () {
    PostRow row(String status, {String at = '2026-12-14 18:00', String lock = '', String links = '', String platforms = 'tiktok,instagram'}) =>
        PostQueue.parse(sheet([
          ['v.mp4', platforms, '', '', 'tt', 'ig', '#ai', at, status, links, '', lock]
        ])).rows.single;

    test('the phone leaves ready rows to the laptop for an hour, then takes them', () {
      expect(PostQueue.dueForPhone([row('ready', at: '2026-12-14 19:30')], now), isEmpty, reason: 'the laptop still has time');
      expect(PostQueue.dueForPhone([row('ready', at: '2026-12-14 18:00')], now), hasLength(1), reason: 'two hours late: the laptop is off');
      expect(PostQueue.dueForPhone([row('ready', at: '2026-12-15 18:00')], now), isEmpty, reason: 'not yet');
    });

    test('"failed: web" goes to the phone at once; drafts, posted and phone failures do not', () {
      expect(PostQueue.dueForPhone([row('failed: web', at: '2026-12-14 19:59')], now), hasLength(1));
      for (final s in ['draft', 'posted', 'failed: phone', 'posting']) {
        expect(PostQueue.dueForPhone([row(s)], now), isEmpty, reason: s);
      }
    });

    test('locks: another poster\'s fresh lock blocks, a stale one does not', () {
      final fresh = PostQueue.lockValue('laptop', now.subtract(const Duration(minutes: 5)));
      final stale = PostQueue.lockValue('laptop', now.subtract(const Duration(hours: 2)));
      expect(PostQueue.dueForPhone([row('failed: web', lock: fresh)], now), isEmpty);
      expect(PostQueue.dueForPhone([row('failed: web', lock: stale)], now), hasLength(1));
      expect(PostQueue.lockedByOther(PostQueue.lockValue('phone', now), 'phone', now), isFalse);
    });

    test('a platform already posted is not posted again', () {
      final r = row('failed: web', links: 'tiktok: https://tiktok.com/@agentsar/video/1');
      expect(r.remaining, ['instagram']);
      expect(PostQueue.addLink(r.links, 'instagram', 'posted (phone)'), 'tiktok: https://tiktok.com/@agentsar/video/1; instagram: posted (phone)');
      expect(PostQueue.dueForPhone([row('failed: web', links: 'tiktok: x; instagram: y')], now), isEmpty);
    });

    test('captions per platform, with the hashtags', () {
      final r = PostQueue.parse(sheet([
        ['v.mp4', 'youtube,tiktok,instagram', 'Title', 'Desc', '', 'IG cap', '#ai #agents', '', 'ready', '', '', '']
      ])).rows.single;
      expect(PostQueue.captionFor(r, 'youtube'), (title: 'Title', caption: 'Desc\n\n#ai #agents'));
      expect(PostQueue.captionFor(r, 'tiktok').caption, 'IG cap\n\n#ai #agents', reason: 'falls back to the Instagram caption');
    });

    test('Drive links and column letters', () {
      expect(PostQueue.driveId('https://drive.google.com/file/d/1AbCdEfGhIjKlMn/view?usp=sharing'), '1AbCdEfGhIjKlMn');
      expect(PostQueue.driveId('https://drive.google.com/open?id=1AbCdEfGhIjKlMn'), '1AbCdEfGhIjKlMn');
      expect(PostQueue.driveId('agent-demo.mp4'), isNull);
      expect([PostQueue.col(0), PostQueue.col(11), PostQueue.col(26)], ['A', 'L', 'AA']);
    });

    test('downloads: s3 url, base64, or a plain url', () {
      expect(PostQueue.downloadFrom({'downloaded_file_content': {'name': 'v.mp4', 's3url': 'https://s3/x'}}).url, 'https://s3/x');
      expect(PostQueue.downloadFrom({'downloaded_file_content': 'A' * 60}).base64, 'A' * 60);
      expect(PostQueue.downloadFrom(jsonEncode({'data': {'s3url': 'https://s3/y'}})).url, 'https://s3/y');
    });
  });

  group('through Composio', () {
    final secure = <String, String>{'hes_composio_key': 'ak_test'};
    late List<List<Object?>> values;
    final calls = <String>[];
    var laptopRaces = false;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      calls.clear();
      laptopRaces = false;
      values = sheet([
        ['v.mp4', 'tiktok', '', '', 'tt', '', '', '2026-12-14 10:00', 'failed: web', '', '', '']
      ]);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => c.method == 'read' ? secure['${(c.arguments as Map)['key']}'] : null);
      Composio.client = MockClient((req) async {
        final slug = req.url.pathSegments.last;
        final args = (jsonDecode(req.body) as Map)['arguments'] as Map;
        calls.add(slug);
        switch (slug) {
          case 'GOOGLESHEETS_SEARCH_SPREADSHEETS':
            return http.Response(jsonEncode({'successful': true, 'data': {'spreadsheets': [{'id': 'SHEET1', 'name': 'Post queue'}]}}), 200);
          case 'GOOGLESHEETS_BATCH_GET':
            if (laptopRaces && calls.contains('GOOGLESHEETS_VALUES_UPDATE')) {
              values[1] = [...values[1]]..[11] = PostQueue.lockValue('laptop', now);
            }
            return http.Response(jsonEncode({'successful': true, 'data': {'valueRanges': [{'values': values}]}}), 200);
          case 'GOOGLESHEETS_VALUES_UPDATE':
            final m = RegExp(r'^([A-Z]+)(\d+)$').firstMatch('${args['range']}')!;
            final c = m.group(1)!.codeUnitAt(0) - 65, r = int.parse(m.group(2)!) - 1;
            while (values[r].length <= c) {
              values[r] = [...values[r], ''];
            }
            values[r] = [...values[r]]..[c] = (args['values'] as List).first.first;
            return http.Response(jsonEncode({'successful': true, 'data': {}}), 200);
        }
        return http.Response(jsonEncode({'successful': false, 'error': 'unknown $slug'}), 200);
      });
    });

    test('finds the Sheet by name once, reads it, and claims a row with a lock it reads back', () async {
      final q = PostQueue();
      final d = await q.read();
      expect(d.rows.single.file, 'v.mp4');
      expect(await q.claim(d.rows.single, now), isTrue);
      expect(values[1][8], 'posting');
      expect('${values[1][11]}', startsWith('phone '));
      expect(calls.where((c) => c == 'GOOGLESHEETS_SEARCH_SPREADSHEETS'), hasLength(1), reason: 'the id is saved');
    });

    test('losing the race to the laptop: no post', () async {
      final q = PostQueue();
      final d = await q.read();
      laptopRaces = true;
      expect(await q.claim(d.rows.single, now), isFalse);
    });
  });

  test('the queue phrases are instant actions', () {
    expect(InstantParser.parse("post this week's shorts")!.actions.single.args['do'], 'post');
    expect(InstantParser.parse('check the post queue')!.actions.single.args['do'], 'check');
    expect(InstantParser.parse('write captions for the queue')!.actions.single.args['do'], 'captions');
    expect(BrainAction.types, contains('post_queue'));
  });
}
