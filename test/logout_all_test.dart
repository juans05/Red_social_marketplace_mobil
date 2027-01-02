// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liveza_mobile/api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('salir de todos los dispositivos solo cierra aquí si el servidor lo confirmó', () async {
    FlutterSecureStorage.setMockInitialValues({});
    var down = true;
    final server = MockClient((r) async {
      if (r.url.path.endsWith('/auth/login')) {
        return http.Response(jsonEncode({'accessToken': 'a', 'refreshToken': 'r', 'user': {'id': 'u1'}}), 200);
      }
      expect(r.url.path, endsWith('/auth/logout-all'));
      return http.Response('{}', down ? 500 : 200);
    });

    await http.runWithClient(() async {
      await api.login('ana@test.pe', 'Clave1234');
      await expectLater(api.logoutAll(), throwsA(isA<ApiException>()));
      expect(api.user.value, isNotNull);
      down = false;
      await api.logoutAll();
      expect(api.user.value, isNull);
    }, () => server);
  });
}
