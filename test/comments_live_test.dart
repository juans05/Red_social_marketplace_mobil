// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liveza_mobile/social.dart';

void main() {
  testWidgets('los comentarios se actualizan con el aviso y al volver a la app', (tester) async {
    final bodies = ['primero'];
    final server = MockClient((_) async => http.Response(
        jsonEncode({
          'items': [
            for (final (i, b) in bodies.indexed) {'id': '$i', 'body': b, 'user': {'id': 'u', 'username': 'ana'}}
          ]
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'}));

    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: CommentsSheet(videoId: 'v', ownerId: 'o'))));
      await tester.pumpAndSettle();
      expect(find.text('primero'), findsOneWidget);

      bodies.add('por aviso');
      commentEvents.add('v');
      await tester.pumpAndSettle();
      expect(find.text('por aviso'), findsOneWidget);

      bodies.add('al volver');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('al volver'), findsOneWidget);
    }, () => server);
  });
}
