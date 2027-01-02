// "find a good pizza place near me" gave pizza 2,374 km away: the position stood in the search words, and nobody looked at the distance.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/tools/map_search.dart';
import 'package:hes/hes/tools/serp.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sent = <Uri>[];
  late List<Map<String, Object?>> hits;
  Map<String, Object?> spot(String n, double lat, double lng) => {'title': n, 'address': 'Main Rd', 'gps_coordinates': {'latitude': lat, 'longitude': lng}};

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    sent.clear();
    MapSearch.forget();
    MapSearch.debugDir = Directory.systemTemp.createTempSync('near');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => c.method == 'read' ? 'serp_test_key' : null);
    Serp.client = MockClient((r) async {
      sent.add(r.url);
      return http.Response(jsonEncode({'local_results': hits}), 200);
    });
    MapSearch.client = MockClient((_) async => http.Response('[]', 200));
  });
  tearDown(() => MapSearch.debugDir = null);

  test('the map is told where they are, rounded, and far places are left out', () async {
    hits = [spot('Far Pizza', 38.2, -84.9), spot('Corner Pizza', 10.02, -70.01)];
    final l = await MapSearch.find('good pizza place near me', lat: 10.00123, lng: -70.00654);
    expect(l.map((s) => s.name), ['Corner Pizza']);
    expect(sent.single.queryParameters['ll'], '@10.001,-70.007,13z');
    expect(sent.single.queryParameters['q'], 'good pizza place');
  });

  test('a place that is really far is still found', () async {
    hits = [spot('Eiffel Tower', 48.858, 2.294)];
    expect((await MapSearch.find('eiffel tower', lat: 10, lng: -70)).single.name, 'Eiffel Tower');
  });
}
