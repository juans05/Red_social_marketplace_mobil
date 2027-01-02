import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/social.dart';

void main() {
  testWidgets('Crear ofrece video, short y LIVE sin desbordarse en una pantalla baja', (t) async {
    t.view.physicalSize = const Size(360, 560);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(onPressed: () => showCreateSheet(c), child: const Text('abrir')))));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    for (final label in ['Subir un video', 'Subir un short', 'Hacer un LIVE']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(t.takeException(), isNull);
  });
}
