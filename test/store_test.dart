import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/store.dart';
import 'package:liveza_mobile/theme.dart';

void main() {
  test('store color comes from the store or falls back to Ventigo fucsia', () {
    expect(storeColor({'themeColor': '#7C3AED'}), const Color(0xFF7C3AED));
    expect(storeColor({'themeColor': null}), fucsiaDark);
    expect(storeColor({'themeColor': 'raro'}), fucsiaDark);
  });

  test('readable color darkens a light pick like the server does', () {
    expect(readableHex('#FFD23F'), '#8B7222');
    expect(readableHex('#7c3aed'), '#7C3AED');
  });

  test('WhatsApp message fills product and price, or greets the store', () {
    final p = {'title': 'Casaca puffer', 'price': '89.00'};
    expect(fillTemplate(null, null), 'Hola, vi tu tienda en Ventigo');
    expect(fillTemplate(null, p), 'Hola, vi en Ventigo «Casaca puffer» a S/ 89.00. ¿Está disponible?');
    expect(fillTemplate('Hola! Quiero [producto] de [precio]', p), 'Hola! Quiero «Casaca puffer» de S/ 89.00');
    expect(fillTemplate('Hola! Quiero [producto]', null), 'Hola, vi tu tienda en Ventigo');
    expect(fillTemplate('Hola, vengo de Ventigo', null), 'Hola, vengo de Ventigo');
  });

  test('open now uses Lima time and says when it opens next', () {
    final hours = {'days': [0, 1, 2, 3, 4, 5], 'open': '09:00', 'close': '19:30'};
    // Lima = UTC-5. Sábado 12 dic 2026, 10:00 en Lima.
    expect(openNow(hours, DateTime.utc(2026, 12, 12, 15)), (open: true, label: 'Abierto ahora · cierra 7:30 pm'));
    // Sábado 20:00 en Lima: el domingo no atiende, abre el lunes.
    expect(openNow(hours, DateTime.utc(2026, 12, 13, 1)), (open: false, label: 'Cerrado · abre lun 9 am'));
    // Lunes 7:00 en Lima: abre hoy.
    expect(openNow(hours, DateTime.utc(2026, 12, 14, 12)), (open: false, label: 'Cerrado · abre hoy 9 am'));
  });

  test('logo palette keeps the logo colors, most used first, without white', () async {
    final pixels = [...List.filled(600, 0xFFE4572E), ...List.filled(300, 0xFF29335C), ...List.filled(100, 0xFFFFFFFF)];
    final colors = await paletteFromPixels(pixels);
    expect(colors, isNotEmpty);
    expect(colors.length, lessThanOrEqualTo(3));
    expect((colors.first.r * 255).round(), greaterThan(180)); // el rojo naranja primero
    expect(colors.any((c) => (c.b * 255).round() > (c.r * 255).round()), isTrue); // y el azul marino
    expect(colors.any((c) => c.r > 0.95 && c.g > 0.95 && c.b > 0.95), isFalse);
  });

  test('days are written short and in order', () {
    expect(daysLabel([5, 0, 1, 2, 3, 4]), 'Lun a sáb');
    expect(daysLabel([0, 2, 4]), 'Lun, mié y vie');
    expect(daysLabel([0, 1, 2, 3, 4, 5, 6]), 'Todos los días');
  });

  testWidgets('info screen stops adding questions at 6 and turns on hours with a default', (t) async {
    final store = {
      'name': 'Moda Lucía',
      'profile': {'faqs': [{'q': '¿Por mayor?', 'a': 'Desde 6'}, {'q': '¿Tallas grandes?', 'a': 'Hasta XXL'}]},
      'taps7d': {'faq': 42, 'whatsapp': 9},
    };
    await t.pumpWidget(MaterialApp(home: StoreInfoScreen(store: store, products: const [], onEditStore: () async {})));
    expect(find.textContaining('42 toques en tus preguntas · 9 te escribieron'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Agregar tu propia pregunta'), 300, scrollable: find.byType(Scrollable).first);
    expect(t.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Agregar tu propia pregunta')).onPressed, isNull);
    await t.scrollUntilVisible(find.text('Mostrar mi horario'), -300, scrollable: find.byType(Scrollable).first);
    await t.tap(find.text('Mostrar mi horario'));
    await t.pump();
    expect(find.text('Abre 9 am'), findsOneWidget);
    expect(find.text('Cierra 7 pm'), findsOneWidget);
  });
}
