import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liveza_mobile/social.dart';

void main() {
  test('canal: sin tienda y con más de 30 minutos', () {
    final now = DateTime.utc(2026, 1, 1, 12);
    Map<String, dynamic> started(int min) => {'startedAt': now.subtract(Duration(minutes: min)).toIso8601String()};
    expect(liveTag(started(30), now), '');
    expect(liveTag(started(48), now), 'Canal · 48 min');
    expect(liveTag(started(130), now), 'Canal · 2 h 10 min');
    expect(liveTag({...started(130), 'store': {'name': 'X'}}, now), 'Tienda');
  });

  testWidgets('Explorar: en vivo, filas por categoría y más shorts al bajar', (tester) async {
    final asked = <String>[];
    Map<String, dynamic> video(String id) => {'id': id, 'viewCount': 1, 'owner': {'username': 'u'}};
    final server = MockClient((r) async {
      final path = r.url.path.split('/v1').last, q = r.url.queryParameters;
      asked.add('$path?${r.url.query}');
      final Object body = switch (path) {
        '/lives' => [
            {'id': 'l1', 'title': 'Podcast', 'startedAt': DateTime.now().subtract(const Duration(hours: 1)).toIso8601String(), 'host': {'username': 'estudio'}}
          ],
        '/categories' => [{'id': 'c1', 'name': 'Moda'}, {'id': 'c2', 'name': 'Vacía'}],
        _ when q['categoryId'] == 'c1' => {'items': [video('a')]},
        _ when q['categoryId'] != null => {'items': []},
        _ when q['cursor'] == null => {'items': [video('a'), for (var i = 0; i < 12; i++) video('b$i')], 'nextCursor': 'z'},
        _ => {'items': [video('fin')], 'nextCursor': null},
      };
      return http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: ExploreScreen()));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('En vivo'), findsOneWidget);
      expect(find.textContaining('Canal · 1 h'), findsOneWidget);
      expect(find.text('Moda'), findsOneWidget);
      expect(find.text('Vacía'), findsNothing);
      for (var i = 0; i < 10; i++) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(asked.where((a) => a.contains('cursor=z')), hasLength(1));
    }, () => server);
  });
}
