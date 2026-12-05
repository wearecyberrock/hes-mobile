import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/sync/hes_api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The Assimilis Link from the phone: HES's brain thinks on the paired Assimilis's own models
/// (Elevedenbot server/api/assimilis_link.py), Desktop or VPS alike.
void main() {
  final bundle = {
    'server_url': 'http://192.168.1.20:8787',
    'fallback_url': 'https://elevedenbot.tech',
    'device_id': 'dev-abc',
    'token': 'hes_${'a' * 43}',
    'hmac_secret': 'f' * 64,
  };

  tearDown(() {
    HesApi.instance.debugPairing = null;
    HesApi.instance.client = http.Client();
  });

  test('a turn goes to the Link path with the device token, history and HES brief', () async {
    late http.Request seen;
    HesApi.instance.debugPairing = HesPairing.parse(jsonEncode(bundle));
    HesApi.instance.client = MockClient((r) async {
      seen = r;
      return http.Response(jsonEncode({'choices': [{'message': {'role': 'assistant', 'content': '{"reply":"ok"}'}}]}), 200);
    });
    final out = await HesApi.instance.linkChat([
      {'role': 'system', 'content': 'You are HES.'},
      {'role': 'user', 'content': 'earlier'},
      {'role': 'assistant', 'content': 'ok'},
      {'role': 'user', 'content': 'how did I sleep?'},
    ]);
    expect(out, '{"reply":"ok"}');
    expect(seen.url.toString(), 'http://192.168.1.20:8787/assimilis-api/v1/link/v1/chat/completions');
    expect(seen.headers['Authorization'], 'Bearer ${bundle['token']}');
    final body = jsonDecode(seen.body) as Map;
    expect(body['model'], 'assimilis');
    expect((body['messages'] as List).length, 4);
  });

  test('away from home Wi-Fi it falls back to the public address', () async {
    final tried = <String>[];
    HesApi.instance.debugPairing = HesPairing.parse(jsonEncode(bundle));
    HesApi.instance.client = MockClient((r) async {
      tried.add(r.url.host);
      if (r.url.host.startsWith('192.168')) throw const SocketException('no route to host');
      return http.Response(jsonEncode({'object': 'list', 'data': [{'id': 'assimilis'}, {'id': 'ollama/llama3'}]}), 200);
    });
    expect(await HesApi.instance.linkModels(), ['assimilis', 'ollama/llama3']);
    expect(tried, ['192.168.1.20', 'elevedenbot.tech']);
  });

  test('a removed device and a refused model give readable errors', () async {
    HesApi.instance.debugPairing = HesPairing.parse(jsonEncode(bundle));
    HesApi.instance.client = MockClient((r) async => http.Response(jsonEncode({'error': {'message': 'nope', 'type': 'authentication_error'}}), 401));
    await expectLater(HesApi.instance.linkChat([{'role': 'user', 'content': 'hi'}]),
        throwsA(isA<HesApiError>().having((e) => e.message, 'm', contains('Pair it again'))));
    HesApi.instance.client = MockClient((r) async =>
        http.Response(jsonEncode({'error': {'message': 'This Assimilis is not lending its models.', 'type': 'permission_error'}}), 403));
    await expectLater(HesApi.instance.linkChat([{'role': 'user', 'content': 'hi'}]),
        throwsA(isA<HesApiError>().having((e) => e.message, 'm', 'Assimilis: This Assimilis is not lending its models.')));
    HesApi.instance.client = MockClient((r) async => http.Response(jsonEncode({'choices': []}), 200));
    await expectLater(HesApi.instance.linkChat([{'role': 'user', 'content': 'hi'}]), throwsA(isA<HesApiError>()));
  });

  test('not paired: no Link call is made', () async {
    HesApi.instance.client = MockClient((r) async => fail('no request expected'));
    HesApi.instance.debugPairing = null;
    // debugPairing null falls back to secure storage, which tests do not have: unpaired.
    await expectLater(HesApi.instance.linkModels(), throwsA(isA<HesApiError>()));
  });

  test('the lend code has the pairing shape an Assimilis accepts', () {
    final code = HesApi.lendCode(url: 'http://192.168.1.44:8080', token: 'hes_${'b' * 43}', deviceId: 'hes-phone');
    final p = HesPairing.parse(code.replaceFirst('"hmac_secret": ""', '"hmac_secret": "x"'));
    expect(p.urls, ['http://192.168.1.44:8080']);
    expect((jsonDecode(code) as Map).keys, ['server_url', 'fallback_url', 'device_id', 'token', 'hmac_secret']);
  });

  // Live: start two Assimilis instances (see the Elevedenbot PR), pair a phone on the lender and revoke another, then
  // write {bundle, revoked_token} to HES_LINK_INFO.
  final info = Platform.environment['HES_LINK_INFO'];
  group('live Assimilis Link', () {
    late Map<String, dynamic> j;
    setUpAll(() => j = jsonDecode(File(info!).readAsStringSync()) as Map<String, dynamic>);

    test('HES thinks on the Assimilis models through the pairing', () async {
      HesApi.instance.debugPairing = HesPairing.parse(jsonEncode(j['bundle']));
      expect(await HesApi.instance.linkModels(), contains('assimilis'));
      final out = await HesApi.instance.linkChat([
        {'role': 'system', 'content': 'You are HES.'},
        {'role': 'user', 'content': 'hello from the phone'},
      ]);
      expect(out, contains('hello from the phone'));
    });

    test('a revoked device cannot borrow', () async {
      final b = {...(j['bundle'] as Map), 'token': j['revoked_token']};
      HesApi.instance.debugPairing = HesPairing.parse(jsonEncode(b));
      await expectLater(HesApi.instance.linkChat([{'role': 'user', 'content': 'x'}]),
          throwsA(isA<HesApiError>().having((e) => e.message, 'm', contains('Pair it again'))));
    });
  }, skip: info == null ? 'set HES_LINK_INFO (see the comment above)' : false);
}
