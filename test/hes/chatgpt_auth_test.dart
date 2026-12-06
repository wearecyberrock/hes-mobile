// "Sign in with ChatGPT" end to end against a stand-in for auth.openai.com and the ChatGPT backend:
// device code → approval wait → token exchange → reply → expired token → refresh → reply.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hes/assimilis/links/chatgpt_auth.dart';
import 'package:hes/assimilis/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _jwt(Map<String, dynamic> claims) {
  String b(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${b({'alg': 'none'})}.${b(claims)}.sig';
}

Stream<String> _lines(String s) => Stream.fromIterable(const LineSplitter().convert(s));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('reply stream', () {
    test('deltas are joined and completed ends it', () async {
      final got = <String>[];
      final text = await ChatGptAuth.readStream(
          _lines('data: {"type":"response.created"}\n\ndata: {"type":"response.output_text.delta","delta":"Hel"}\n\n'
              'data: {"type":"response.output_text.delta","delta":"lo ✓"}\n\ndata: {"type":"response.completed"}\n\ndata: {"type":"response.output_text.delta","delta":"x"}\n'),
          onDelta: got.add);
      expect(text, 'Hello ✓');
      expect(got, ['Hel', 'lo ✓']);
    });

    test('failed and empty replies throw', () async {
      await expectLater(ChatGptAuth.readStream(_lines('data: {"type":"response.failed","response":{"error":{"message":"model not supported"}}}\n')),
          throwsA(predicate((e) => '$e'.contains('model not supported'))));
      await expectLater(ChatGptAuth.readStream(_lines('data: {"type":"response.completed"}\n')), throwsException);
      await expectLater(ChatGptAuth.readStream(_lines(': keep-alive\n')), throwsException);
    });
  });

  test('account headers come from the access token, residency included', () {
    final t = {
      'access_token': _jwt({
        'https://api.openai.com/auth': {'chatgpt_account_id': 'acct-1', 'chatgpt_data_residency': 'eu'},
      }),
    };
    expect(ChatGptAuth.accountHeaders(t), {'ChatGPT-Account-ID': 'acct-1', 'x-openai-internal-codex-residency': 'eu'});
    expect(ChatGptAuth.accountHeaders({'id_token': _jwt({'https://api.openai.com/auth': {'chatgpt_account_id': 'acct-2'}})}), {'ChatGPT-Account-ID': 'acct-2'});
    expect(ChatGptAuth.accountHeaders(null), isEmpty);
  });

  group('sign-in and chat against a stand-in server', () {
    late HttpServer server;
    final secure = <String, String>{};
    final log = <String>[];
    var polls = 0;
    var issued = 0;
    var refreshes = 0;
    var lastBody = '';
    final asked = <String>[];
    var catalogAsks = <String>[];
    String access(int n) => _jwt({
          'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          'https://api.openai.com/auth': {'chatgpt_account_id': 'acct-9'},
          'n': n,
        });
    late String liveToken;

    setUpAll(() async {
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async {
        final a = (c.arguments as Map?) ?? {};
        switch (c.method) {
          case 'write':
            secure['${a['key']}'] = '${a['value']}';
          case 'read':
            return secure['${a['key']}'];
          case 'delete':
            secure.remove('${a['key']}');
        }
        return null;
      });
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final body = await utf8.decoder.bind(req).join();
        final ct = req.headers.contentType?.mimeType ?? '';
        log.add('${req.method} ${req.uri.path} $ct');
        void json(int code, Object o) {
          req.response
            ..statusCode = code
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(o));
          req.response.close();
        }

        switch (req.uri.path) {
          case '/api/accounts/deviceauth/usercode':
            expect(jsonDecode(body)['client_id'], ChatGptAuth.clientId);
            return json(200, {'device_auth_id': 'dev-1', 'user_code': 'ABCD-1234', 'interval': '1'});
          case '/api/accounts/deviceauth/token':
            if (++polls < 2) return json(403, {'error': 'pending'});
            return json(200, {'authorization_code': 'auth-code', 'code_verifier': 'verifier'});
          case '/oauth/token':
            expect(ct, 'application/x-www-form-urlencoded'); // the token endpoint takes a form, not JSON
            final f = Uri.splitQueryString(body);
            expect(f['client_id'], ChatGptAuth.clientId);
            expect(f.containsKey('scope'), isFalse);
            if (f['grant_type'] == 'authorization_code') {
              expect(f['code'], 'auth-code');
              expect(f['code_verifier'], 'verifier');
              expect(f['redirect_uri'], '${ChatGptAuth.issuerUrl}/deviceauth/callback');
              liveToken = access(++issued);
              return json(200, {'access_token': liveToken, 'refresh_token': 'r1', 'id_token': _jwt({'email': 'jin@example.com'}), 'expires_in': 3600});
            }
            expect(f['grant_type'], 'refresh_token');
            expect(f['refresh_token'], 'r1');
            refreshes++;
            liveToken = access(++issued);
            return json(200, {'access_token': liveToken, 'expires_in': 3600}); // no new refresh token: keep r1
          case '/codex/models':
            expect(req.headers.value('authorization'), 'Bearer $liveToken');
            expect(req.headers.value('chatgpt-account-id'), 'acct-9');
            catalogAsks.add(req.uri.queryParameters['client_version'] ?? '');
            // As the real backend: the newest client version sees the account's whole list.
            if (req.uri.queryParameters['client_version'] != '99.0.0') return json(200, {'models': []});
            return json(200, {
              'models': [
                {'slug': 'gpt-5.4', 'priority': 5, 'visibility': 'list'},
                {'slug': 'gpt-5.6-sol', 'priority': 1, 'visibility': 'list'},
                {'slug': 'codex-auto-review', 'priority': 0, 'visibility': 'hide'},
              ],
            });
          case '/codex/responses':
            lastBody = body;
            if (req.headers.value('authorization') != 'Bearer $liveToken') return json(401, {'error': 'expired'});
            expect(req.headers.value('chatgpt-account-id'), 'acct-9');
            final model = '${jsonDecode(body)['model']}';
            asked.add(model);
            if (model == 'gpt-6-sol') {
              return json(400, {'detail': "The 'gpt-6-sol' model is not supported when using Codex with a ChatGPT account."});
            }
            expect(model, anyOf('gpt-5.5', 'gpt-5.6-sol'));
            req.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
            req.response.write('data: {"type":"response.output_text.delta","delta":"Hi "}\n\n'
                'data: {"type":"response.output_text.delta","delta":"Jin ✓"}\n\ndata: {"type":"response.completed"}\n\n');
            return req.response.close();
        }
        return json(404, {});
      });
      final base = 'http://127.0.0.1:${server.port}';
      ChatGptAuth.issuerUrl = base;
      ChatGptAuth.responsesUrl = '$base/codex/responses';
      ChatGptAuth.modelsUrl = '$base/codex/models';
      ChatGptAuth.pollFloor = const Duration(milliseconds: 50);
      ChatGptAuth.launch = (u) async {
        log.add('open ${u.path}');
        return true;
      };
    });

    tearDownAll(() => server.close(force: true));

    test('device sign-in, reply, expired token, refresh, reply', () async {
      String? shown;
      final msg = await ChatGptAuth.instance.signIn(onCode: (c, page) => shown = c);
      expect(shown, 'ABCD-1234');
      expect(msg, 'Signed in to ChatGPT as jin@example.com.');
      expect(log, contains('open /codex/device'));
      expect(await ChatGptAuth.instance.signedIn, isTrue);
      expect(secure.keys, contains('asm_chatgpt_tokens'));

      expect(await ChatGptAuth.instance.chat([{'role': 'user', 'content': 'hi'}], model: 'gpt-5.5'), 'Hi Jin ✓');

      // The server revokes the token: the next reply refreshes once and goes through.
      liveToken = 'revoked';
      expect(await ChatGptAuth.instance.chat([{'role': 'user', 'content': 'again'}], model: 'gpt-5.5'), 'Hi Jin ✓');
      expect(refreshes, 1);
      expect((jsonDecode(secure['asm_chatgpt_tokens']!) as Map)['refresh_token'], 'r1');

      // Two calls at once while the token is stale share one refresh.
      final t = jsonDecode(secure['asm_chatgpt_tokens']!) as Map<String, dynamic>;
      t['expires_at'] = 0;
      secure['asm_chatgpt_tokens'] = jsonEncode(t);
      await ChatGptAuth.instance.signOut();
      secure['asm_chatgpt_tokens'] = jsonEncode(t);
      final rs = await Future.wait([
        ChatGptAuth.instance.chat([{'role': 'user', 'content': 'a'}], model: 'gpt-5.5'),
        ChatGptAuth.instance.chat([{'role': 'user', 'content': 'b'}], model: 'gpt-5.5'),
      ]);
      expect(rs, ['Hi Jin ✓', 'Hi Jin ✓']);
      expect(refreshes, 2);

      // A photo rides on the last user message as input_image.
      await ChatGptAuth.instance.chat([
        {'role': 'user', 'content': 'earlier'},
        {'role': 'assistant', 'content': 'ok'},
        {'role': 'user', 'content': 'what is on this plate?'},
      ], model: 'gpt-5.5', image: Uint8List.fromList([1, 2, 3]));
      final input = (jsonDecode(lastBody) as Map)['input'] as List;
      final parts = [for (final m in input) ((m as Map)['content'] as List).map((p) => (p as Map)['type']).toList()];
      expect(parts, [
        ['input_text'],
        ['output_text'],
        ['input_text', 'input_image'],
      ]);
      expect(jsonEncode(input.last), contains('data:image/jpeg;base64,AQID'));
    });

    test('a model the account does not have moves to the account\'s own best model, and stays there', () async {
      final settings = await AssimilisSettings.get();
      await settings.setBlob('chatgpt_model', 'gpt-6-sol');
      // An old list from before: the picked model looks allowed, so the first try is the refused one.
      await settings.setBlob('chatgpt_models', jsonEncode({'at': DateTime.now().millisecondsSinceEpoch ~/ 1000, 'models': ['gpt-6-sol', 'gpt-5.5']}));
      asked.clear();
      catalogAsks = [];
      expect(await ChatGptAuth.instance.chat([{'role': 'user', 'content': 'hi'}]), 'Hi Jin ✓');
      expect(asked, ['gpt-6-sol', 'gpt-5.6-sol']);
      expect(catalogAsks, ['99.0.0']);
      expect(settings.blob('chatgpt_model'), 'gpt-5.6-sol');
      expect(await ChatGptAuth.instance.accountModels(), ['gpt-5.6-sol', 'gpt-5.4']);

      asked.clear();
      expect(await ChatGptAuth.instance.chat([{'role': 'user', 'content': 'again'}]), 'Hi Jin ✓');
      expect(asked, ['gpt-5.6-sol']);
    });
  });

  test('catalog ranking and refused-model detection', () {
    expect(
        ChatGptAuth.rankModels([
          {'slug': 'b', 'priority': 2},
          {'slug': 'a', 'priority': 2},
          {'slug': 'top', 'priority': 0},
          {'slug': 'hidden', 'priority': -1, 'visibility': 'hide'},
          {'slug': 'top', 'priority': 9},
          'junk',
          {'slug': 'none'},
        ]),
        ['top', 'a', 'b', 'none']);
    expect(ChatGptAuth.rankModels(null), isEmpty);
    expect(ChatGptAuth.modelRefused(400, '{"detail":"The \'gpt-6-sol\' model is not supported when using Codex with a ChatGPT account."}'), isTrue);
    expect(ChatGptAuth.modelRefused(400, '{"detail":"Invalid input: messages"}'), isFalse);
    expect(ChatGptAuth.modelRefused(500, 'model not supported'), isFalse);
  });
}
