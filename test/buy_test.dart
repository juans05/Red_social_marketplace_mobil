import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/shop.dart';

void main() {
  testWidgets('delivery: says what is missing instead of a dead button, and accepts a phone written with spaces', (t) async {
    await t.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    Object? result;
    ubigeoTree = {'Lima': {'Lima': [['150116', 'Lince']]}};
    addTearDown(() => ubigeoTree = null);
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () async => result = await Navigator.push(c, MaterialPageRoute(builder: (_) => const DeliveryScreen(store: {'deliveryFee': '20'}, subtotal: '20'))), child: const Text('abrir')))));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Quién recibe'), 'Ana');
    await t.enterText(find.widgetWithText(TextField, 'Dirección (calle, número, dpto.)'), 'Av. Uno 123');
    for (final (label, option) in [('Departamento', 'Lima'), ('Provincia', 'Lima'), ('Distrito', 'Lince')]) {
      await t.tap(find.widgetWithText(DropdownButtonFormField<String>, label));
      await t.pumpAndSettle();
      await t.tap(find.text(option).last);
      await t.pumpAndSettle();
    }
    await t.tap(find.text('Continuar al pago'));
    await t.pumpAndSettle();
    expect(find.text('Escribe un celular válido, por ejemplo 987 654 321'), findsOneWidget);
    expect(result, isNull);
    await t.enterText(find.widgetWithText(TextField, 'Celular'), '987 654-321');
    await t.tap(find.text('Continuar al pago'));
    await t.pumpAndSettle();
    expect(((result as Map)['address'] as Map)['phone'], '987654321');
    expect(((result as Map)['address'] as Map)['ubigeo'], '150116');
  });

  testWidgets('a product with sizes tells you to choose one', (t) async {
    const p = {'id': 'p1', 'title': 'Chompa', 'price': '50', 'stock': 2, 'images': [], 'options': ['S', 'M']};
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(onPressed: () => showHoldSheet(c, p), child: const Text('abrir')))));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    expect(find.text('Elige una opción para separar'), findsOneWidget);
    await t.tap(find.text('M'));
    await t.pump();
    expect(find.text('Elige una opción para separar'), findsNothing);
  });
}
