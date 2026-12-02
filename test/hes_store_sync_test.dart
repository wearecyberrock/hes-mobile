import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes_mobile/hes/hes_engine.dart';
import 'package:hes_mobile/hes/hes_store.dart';
import 'package:hes_mobile/links/hermes_link.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

HesData _testData() => HesData(
      {
        'flesh.strength': {'id': 'flesh.strength', 'name': 'Strength', 'short': 'STR', 'branch': 'flesh'},
      },
      [
        {
          'id': 'flesh',
          'name': 'Flesh',
          'stats': [
            {'id': 'flesh.strength', 'name': 'Strength', 'short': 'STR'},
          ],
        },
      ],
      {'fallback': 'Wanderer', 'classes': const []},
      const [],
      {
        'pushups': {
          'id': 'pushups',
          'name': 'Push-ups',
          'kind': 'count',
          'unit': 'reps',
          'xp': 10,
          'feeds': [
            {'stat': 'flesh.strength', 'gain': 0.2, 'per': 20},
          ],
        },
      },
    );

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('hes_store_test_');
  });

  tearDown(() async {
    if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
  });

  test('retains queued events on HTTP 502 and avoids double-logging on idempotent retry', () async {
    var opsPosts = 0;
    var serverHealthy = false;
    final serverEvents = <Map<String, dynamic>>[];

    final mock = MockClient((req) async {
      if (req.url.path == '/assimilis-api/v1/login') {
        return http.Response(
          jsonEncode({'authenticated': true}),
          200,
          headers: {'set-cookie': '__Host-assimilis_account=tok; Path=/'},
        );
      }
      if (req.url.path == '/assimilis-api/v1/hes/profile') {
        return http.Response(jsonEncode({'error': 'server_error'}), 500);
      }
      if (req.url.path == '/assimilis-api/v1/hes/ops') {
        opsPosts++;
        final body = jsonDecode(req.body) as Map;
        final op = (body['ops'] as List).first as Map;
        if (!serverHealthy) {
          // Simulate server accepting the write before the response was lost (502).
          serverEvents.add({
            'id': 'srv-1',
            'module': op['module'],
            'quantity': op['quantity'],
            'at': op['at'],
            'status': 'applied',
          });
          return http.Response(jsonEncode({'error': 'gateway_timeout'}), 502);
        }
        return http.Response(jsonEncode({'result': {'ok': true}}), 200);
      }
      if (req.url.path == '/assimilis-api/v1/hes/events') {
        if (!serverHealthy) return http.Response(jsonEncode({'error': 'gateway_timeout'}), 502);
        return http.Response(jsonEncode({'events': serverEvents}), 200);
      }
      return http.Response('not found', 404);
    });

    final link = HermesLink.forTest(client: mock);
    await link.configure('https://elevedenbot.tech', 'shakir', 'secret');
    final store = HesStore.forTest(link: link, storageDir: tmpDir, data: _testData());

    await store.log('pushups', 25);
    // Server returned 502, so event remains queued.
    expect(store.queuedCount, 1);

    // Server recovers: flush checks /hes/events, sees matching event already recorded, and clears queue without re-posting!
    final postsBeforeRecovery = opsPosts;
    serverHealthy = true;
    final flushed = await store.flushQueue();
    expect(flushed, 1);
    expect(store.queuedCount, 0);
    expect(opsPosts, postsBeforeRecovery);
  });

  test('sets needsServerOnboarding when V2 returns 409 onboarding_required', () async {
    final mock = MockClient((req) async {
      if (req.url.path == '/assimilis-api/v1/login') {
        return http.Response(
          jsonEncode({'authenticated': true}),
          200,
          headers: {'set-cookie': '__Host-assimilis_account=tok; Path=/'},
        );
      }
      if (req.url.path == '/assimilis-api/v1/hes/profile') {
        return http.Response(jsonEncode({'error': 'onboarding_required'}), 409);
      }
      return http.Response('not found', 404);
    });

    final link = HermesLink.forTest(client: mock);
    await link.configure('https://elevedenbot.tech', 'shakir', 'secret');
    final store = HesStore.forTest(link: link, storageDir: tmpDir, data: _testData());
    await store.state();
    expect(store.needsServerOnboarding, isTrue);
  });
}
