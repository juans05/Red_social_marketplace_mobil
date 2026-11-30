import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/live.dart';
import 'package:liveza_mobile/shop.dart';

void main() {
  final product = {'id': 'p1', 'title': 'Chompa de alpaca', 'price': '120.00', 'stock': 2, 'images': [], 'options': ['S', 'M']};

  testWidgets('in a LIVE, "Separar" stays disabled until a size is chosen', (t) async {
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(onPressed: () => showHoldSheet(c, product, liveId: 'l1'), child: const Text('abrir')))));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    FilledButton separar() => t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Separar 30 min'));
    expect(separar().onPressed, isNull);
    await t.tap(find.text('M'));
    await t.pump();
    expect(separar().onPressed, isNotNull);
    expect(find.textContaining('Nadie ve qué separaste'), findsOneWidget);
  });

  testWidgets('outside a LIVE the same sheet adds to the cart', (t) async {
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(onPressed: () => showHoldSheet(c, product), child: const Text('abrir')))));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    FilledButton add() => t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Agregar al carrito'));
    expect(add().onPressed, isNull);
    await t.tap(find.text('S'));
    await t.pump();
    expect(add().onPressed, isNotNull);
  });

  testWidgets('the live catalog labels each product state in words', (t) async {
    final items = [
      {'id': 'a', 'title': 'Casaca', 'price': '90', 'stock': 1, 'images': [], 'state': 'OFFER', 'offerPrice': '63'},
      {'id': 'b', 'title': 'Polo', 'price': '40', 'stock': 3, 'images': [], 'state': 'UPCOMING'},
    ];
    await t.pumpWidget(MaterialApp(home: Scaffold(body: CatalogSheet(items: items, onTap: (_) {}))));
    expect(find.text('Oferta'), findsOneWidget);
    expect(find.text('Próximo'), findsOneWidget);
    expect(find.text('S/ 63.00'), findsOneWidget);
  });

  test('clock and countdown text', () {
    expect(clock(const Duration(seconds: 161)), '2:41');
    expect(clock(const Duration(seconds: -1)), '0:00');
    expect(left(DateTime.now().subtract(const Duration(seconds: 1))), 'vencido');
  });
}
