import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes_mobile/links/hermes_link.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('normalizeServerUrl enforces HTTPS by default and allows loopback or opt-in HTTP', () {
    expect(normalizeServerUrl('https://elevedenbot.tech/'), 'https://elevedenbot.tech');
    expect(normalizeServerUrl('http://127.0.0.1:8793/'), 'http://127.0.0.1:8793');
    expect(() => normalizeServerUrl('http://192.168.1.50:8793'), throwsA(isA<HermesConfigException>()));
    expect(normalizeServerUrl('http://192.168.1.50:8793/', allowHttp: true), 'http://192.168.1.50:8793');
    expect(() => normalizeServerUrl('https://user:pass@elevedenbot.tech'), throwsA(isA<HermesConfigException>()));
  });

  test('authenticates against /assimilis-api/v1/login with username+password and retries once on 401', () async {
    var logins = 0;
    var profileCalls = 0;
    final mock = MockClient((req) async {
      if (req.url.path == '/assimilis-api/v1/login') {
        logins++;
        final body = jsonDecode(req.body) as Map;
        expect(body['username'], 'shakir');
        expect(body['password'], 'secret-pass');
        expect(req.headers['Origin'], 'https://elevedenbot.tech');
        return http.Response(
          jsonEncode({'authenticated': true, 'session': 'account'}),
          200,
          headers: {'set-cookie': '__Host-assimilis_account=tok-$logins; Path=/; HttpOnly; Secure'},
        );
      }
      if (req.url.path == '/assimilis-api/v1/hes/profile') {
        profileCalls++;
        if (profileCalls == 1) {
          return http.Response(jsonEncode({'error': 'authentication_required'}), 401);
        }
        expect(req.headers['Cookie'], contains('__Host-assimilis_account=tok-2'));
        return http.Response(jsonEncode({'profile': {'level': 5}}), 200);
      }
      return http.Response('not found', 404);
    });

    final link = HermesLink.forTest(client: mock);
    await link.configure('https://elevedenbot.tech', 'shakir', 'secret-pass');
    final resp = await link.getAuthenticated('hes/profile');
    expect(resp.statusCode, 200);
    expect(logins, 2);
    expect(profileCalls, 2);
    expect(link.status.value.kind, ConnectionStateKind.connected);
  });

  test('falls back to /v1/login when /assimilis-api/v1/login returns 404 (direct local port)', () async {
    final mock = MockClient((req) async {
      if (req.url.path == '/assimilis-api/v1/login') return http.Response('not found', 404);
      if (req.url.path == '/v1/login') {
        return http.Response(
          jsonEncode({'authenticated': true}),
          200,
          headers: {'set-cookie': 'assimilis_session=local-tok; Path=/'},
        );
      }
      if (req.url.path == '/v1/me') {
        return http.Response(jsonEncode({'user': {'username': 'shakir', 'display_name': 'Shakir'}}), 200);
      }
      return http.Response('not found', 404);
    });

    final link = HermesLink.forTest(client: mock);
    await link.configure('http://127.0.0.1:8793', 'shakir', 'secret-pass');
    final msg = await link.testConnection();
    expect(msg, contains('Shakir'));
    expect(link.status.value.kind, ConnectionStateKind.connected);
  });

  test('surfaces authError on 401 bad credentials instead of appearing offline', () async {
    final mock = MockClient((req) async {
      return http.Response(jsonEncode({'error': 'authentication_required'}), 401);
    });
    final link = HermesLink.forTest(client: mock);
    await link.configure('https://elevedenbot.tech', 'shakir', 'wrong-pass');
    await expectLater(link.testConnection(), throwsA(isA<HermesAuthException>()));
    expect(link.status.value.kind, ConnectionStateKind.authError);
  });
}
