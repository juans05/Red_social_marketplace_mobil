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

  testWidgets('outside a LIVE the same sheet uses the same verb: Separar', (t) async {
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(onPressed: () => showHoldSheet(c, product), child: const Text('abrir')))));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    FilledButton add() => t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Separar 30 min'));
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

  testWidgets('variants: a sold-out color/size is crossed out and cannot be added, the rest can', (t) async {
    await t.binding.setSurfaceSize(const Size(500, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final polo = {
      'id': 'p2', 'title': 'Polo', 'price': '39.90', 'stock': 3, 'images': [], 'options': ['Rojo / S', 'Rojo / M', 'Azul / S', 'Azul / M'],
      'variantGroups': [{'name': 'Color', 'values': ['Rojo', 'Azul']}, {'name': 'Talla', 'values': ['S', 'M']}],
      'variants': [{'label': 'Rojo / S', 'stock': 1}, {'label': 'Rojo / M', 'stock': 0}, {'label': 'Azul / S', 'stock': 0}, {'label': 'Azul / M', 'stock': 2}],
    };
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(onPressed: () => showHoldSheet(c, polo), child: const Text('abrir')))));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    FilledButton add() => t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Separar 30 min'));
    await t.tap(find.text('Rojo'));
    await t.pump();
    expect(add().onPressed, isNull); // falta la talla
    Text m() => t.widget<Text>(find.text('M'));
    expect(m().style?.decoration, TextDecoration.lineThrough);
    await t.tap(find.text('M'));
    await t.pump();
    expect(find.text('Agotado en Rojo / M'), findsOneWidget);
    expect(add().onPressed, isNull);
    await t.tap(find.text('S'));
    await t.pump();
    expect(find.text('Quedan 1 en Rojo / S'), findsOneWidget);
    expect(add().onPressed, isNotNull);
  });

  testWidgets('product form: color × size makes a stock row per combination', (t) async {
    await t.binding.setSurfaceSize(const Size(500, 2000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(const MaterialApp(home: ProductForm()));
    expect(find.widgetWithText(TextField, 'Stock'), findsOneWidget);
    await t.tap(find.text('Color'));
    await t.pump();
    await t.enterText(find.widgetWithText(TextField, 'Rojo, Azul…'), 'Rojo, Azul');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    await t.tap(find.text('Talla'));
    await t.pump();
    await t.enterText(find.widgetWithText(TextField, 'S, M, L'), 'S,M');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    for (final l in ['Rojo / S', 'Rojo / M', 'Azul / S', 'Azul / M']) {
      expect(find.text(l), findsOneWidget);
    }
    expect(find.widgetWithText(TextField, 'Stock'), findsNothing); // el total sale de las combinaciones
    expect(variantCombos([['a', 'b'], ['1']]), [['a', '1'], ['b', '1']]);
  });

  test('cobrado hoy: only payments confirmed today, split by Yape and Plin', () {
    final now = DateTime(2026, 12, 5, 18);
    Map<String, dynamic> o(String status, String method, String total, DateTime? reviewedAt) => {
          'status': status,
          'paymentMethod': method,
          'total': total,
          'paymentAttempts': [if (reviewedAt != null) {'reviewedAt': reviewedAt.toIso8601String()}],
        };
    final r = collectedToday([
      o('PAID', 'YAPE', '67.80', DateTime(2026, 12, 5, 10)),
      o('FULFILLED', 'YAPE', '32.20', DateTime(2026, 12, 5, 9)),
      o('SHIPPED', 'PLIN', '39.90', DateTime(2026, 12, 5, 11)),
      o('PAYMENT_UNDER_REVIEW', 'PLIN', '50.00', null), // aún no confirmado
      o('PAID', 'PLIN', '10.00', DateTime(2026, 12, 4, 23)), // ayer
      o('CANCELLED', 'YAPE', '99.00', DateTime(2026, 12, 5, 12)),
    ], now);
    expect(r['YAPE'], (100.0, 2));
    expect(r['PLIN'], (39.9, 1));
  });
}
