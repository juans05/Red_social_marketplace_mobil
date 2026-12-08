import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/main.dart';
import 'package:liveza_mobile/theme.dart';

void main() {
  Future<void> pumpAuth(WidgetTester t) =>
      t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: const AuthScreen()));

  FilledButton submitButton(WidgetTester t) => t.widget<FilledButton>(find.byType(FilledButton));

  testWidgets('registration stays disabled until both terms and privacy are ticked (RF-001)', (t) async {
    await pumpAuth(t);
    await t.tap(find.text('¿No tienes cuenta? Regístrate'));
    await t.pump();
    expect(submitButton(t).onPressed, isNull);

    await t.ensureVisible(find.byType(Checkbox).first);
    await t.tap(find.byType(Checkbox).first);
    await t.pump();
    expect(submitButton(t).onPressed, isNull, reason: 'falta la privacidad');

    await t.ensureVisible(find.byType(Checkbox).last);
    await t.tap(find.byType(Checkbox).last);
    await t.pump();
    expect(submitButton(t).onPressed, isNotNull);
  });

  test('password rule matches the backend', () {
    expect(passwordProblem('Corta1'), 'Mínimo 8 caracteres');
    expect(passwordProblem('sinmayus1'), 'Falta una mayúscula');
    expect(passwordProblem('SINMINUS1'), 'Falta una minúscula');
    expect(passwordProblem('SoloLetras'), 'Falta un número o un símbolo');
    expect(passwordProblem('Secreta123'), isNull);
    expect(passwordProblem('Secreta!!'), isNull);
  });

  testWidgets('login links to password recovery carrying the typed email', (t) async {
    await pumpAuth(t);
    await t.enterText(find.widgetWithText(TextField, 'Correo'), 'ana@test.pe');
    await t.tap(find.text('¿Olvidaste tu contraseña?'));
    await t.pumpAndSettle();
    expect(find.text('Recuperar contraseña'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'ana@test.pe'), findsOneWidget);
  });
}
