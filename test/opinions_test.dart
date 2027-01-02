// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liveza_mobile/social.dart';

void main() {
  testWidgets('las opiniones muestran etiquetas y tema, y «Compraron» pide solo compradores', (tester) async {
    final asked = <String>[];
    final server = MockClient((r) async {
      asked.add(r.url.query);
      return http.Response(
          jsonEncode({
            'items': [
              {'id': '1', 'body': 'Vale la pena', 'bought': true, 'topic': 'PRODUCT', 'likeCount': 24, 'user': {'id': 'u', 'username': 'ana'}}
            ]
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: CommentsSheet(videoId: 'v', ownerId: 'o'))));
      await tester.pumpAndSettle();
      expect(find.text('COMPRÓ'), findsOneWidget);
      expect(find.text('· Producto'), findsOneWidget);
      expect(find.text('24'), findsOneWidget);

      await tester.tap(find.text('Compraron'));
      await tester.pumpAndSettle();
      expect(asked, ['sort=top', 'sort=top&buyers=1']);
    }, () => server);
  });
}
