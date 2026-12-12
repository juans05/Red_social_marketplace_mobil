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

  test('days are written short and in order', () {
    expect(daysLabel([5, 0, 1, 2, 3, 4]), 'Lun a sáb');
    expect(daysLabel([0, 2, 4]), 'Lun, mié y vie');
    expect(daysLabel([0, 1, 2, 3, 4, 5, 6]), 'Todos los días');
  });
}
