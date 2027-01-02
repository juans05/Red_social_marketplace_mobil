import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/social.dart';

void main() {
  testWidgets('cabecera del perfil: cabe en un teléfono angosto con textos largos', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ProfileHeader(profile: {
            'username': 'ana',
            'displayName': 'Ana María de los Ángeles Fernández Quispe',
            'bio': 'Vendo ropa de temporada. LIVE todos los viernes a las 8 de la noche.',
            'website': 'ana.pe',
            'videos': 24,
            'followers': 12400,
            'following': 180,
          }),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('seguidores'), findsOneWidget);
    expect(find.text('ana.pe'), findsOneWidget);
  });
}
