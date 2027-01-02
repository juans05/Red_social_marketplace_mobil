import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/live.dart';

void main() {
  testWidgets('Crear emisión: pide título y normas antes de dejar avanzar', (t) async {
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: CreateScreen()));
    FilledButton button(String label) => t.widget<FilledButton>(find.widgetWithText(FilledButton, label));

    expect(find.text('Crear emisión'), findsOneWidget);
    expect(button('Siguiente').onPressed, isNull);
    await t.enterText(find.widgetWithText(TextField, 'Título (obligatorio)'), 'Ofertas de polos');
    await t.pump();
    await t.tap(find.text('Siguiente'));
    await t.pumpAndSettle();
    expect(find.text('Mostrar el chat a quienes miran'), findsOneWidget);
    await t.tap(find.text('Siguiente'));
    await t.pumpAndSettle();
    expect(find.text('Súper amigos'), findsOneWidget); // social: se elige el público
    expect(button('Hecho').onPressed, isNull); // falta aceptar las normas
    await t.tap(find.text('No usaré música ajena y cumpliré las normas'));
    await t.pump();
    expect(button('Hecho').onPressed, isNotNull);
    expect(t.takeException(), isNull);
  });
}
