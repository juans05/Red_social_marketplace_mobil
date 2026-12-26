import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/branches.dart';
import 'package:liveza_mobile/challenges.dart';
import 'package:liveza_mobile/shop.dart';

Widget _open(void Function(BuildContext) f) => MaterialApp(home: Builder(builder: (c) => Scaffold(body: TextButton(onPressed: () => f(c), child: const Text('abrir')))));

void main() {
  test('a bag group is named after who gets paid, and lists its payment methods', () {
    final g = {'store': {'name': 'Moda Ana', 'yapeNumber': '999'}, 'branch': {'id': 'b1', 'name': 'Miraflores'}, 'methods': ['YAPE', 'TRANSFER']};
    expect(collectorName(g), 'Moda Ana · Miraflores');
    expect(methodsOf(g), ['YAPE', 'TRANSFER']);
    // Un servidor anterior no manda sucursal ni medios.
    expect(collectorName({'store': {'name': 'Moda Ana'}}), 'Moda Ana');
    expect(methodsOf({'store': {'name': 'Moda Ana', 'plinNumber': '988'}}), ['PLIN']);
  });

  test('collected today keeps transfers apart from Yape and Plin', () {
    final now = DateTime(2026, 12, 19, 15);
    Map<String, dynamic> o(String m, String total) => {'status': 'PAID', 'paymentMethod': m, 'total': total, 'paymentAttempts': [{'reviewedAt': now.toIso8601String()}]};
    final t = collectedToday([o('YAPE', '10'), o('TRANSFER', '200'), o('PLIN', '5')], now);
    expect([t['YAPE'], t['PLIN'], t['TRANSFER']], [(10, 1), (5, 1), (200, 1)]);
  });

  test('where to pay: number and name, or bank account and holder', () {
    final o = {'paymentMethod': 'TRANSFER', 'payTo': {'bankName': 'BCP', 'bankAccount': '19112345678901', 'bankHolder': 'Ana Ríos'}, 'store': {}};
    expect(destinationOf(o), (number: '19112345678901', name: 'BCP · Ana Ríos'));
    expect(destinationOf({'paymentMethod': 'YAPE', 'payTo': {'yapeNumber': '999', 'yapeName': 'Ana R.'}, 'store': {}}), (number: '999', name: 'Ana R.'));
    expect(destinationOf({'paymentMethod': 'PLIN', 'store': {'name': 'Moda', 'plinNumber': '988'}}), (number: '988', name: 'Moda'));
  });

  testWidgets('with branches, stock and price are those of the chosen branch', (t) async {
    await t.binding.setSurfaceSize(const Size(500, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final p = {
      'id': 'p1', 'title': 'Casaca', 'price': '100.00', 'stock': 3, 'images': [], 'options': [],
      'branchStock': [{'branchId': 'a', 'label': '', 'stock': 0}, {'branchId': 'b', 'label': '', 'stock': 3}],
      'store': {'name': 'Moda Ana', 'slug': 'moda', 'branches': [{'id': 'a', 'name': 'Gamarra', 'salePercent': 0}, {'id': 'b', 'name': 'Miraflores', 'salePercent': 20}]},
    };
    await t.pumpWidget(_open((c) => showHoldSheet(c, p)));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    FilledButton separar() => t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Separar 30 min'));
    expect(find.text('S/ 80.00'), findsOneWidget); // empieza en la primera con stock
    expect(separar().onPressed, isNotNull);
    await t.tap(find.text('Gamarra'));
    await t.pump();
    expect(find.text('S/ 100.00'), findsOneWidget);
    expect(separar().onPressed, isNull);
  });

  test('who is selling: company and branch only when it helps to tell them apart', () {
    final p = {'seller': {'storeName': 'Moda Ana', 'branchName': 'Miraflores'}};
    expect(sellerLabel(p, 2), 'Moda Ana · Miraflores');
    expect(sellerLabel({'seller': {'storeName': 'Moda Ana', 'branchName': null}}, 1), isNull); // una sola tienda: ya se sabe
    expect(sellerLabel({}, 2), isNull);
  });

  test('the price in a LIVE is the better one between the offer and the branch discount', () {
    final p = {'price': '100', 'salePrice': '80.00'};
    expect(livePrice(p, {'offerPrice': '90'}), '80.00');
    expect(livePrice(p, {'offerPrice': '70'}), '70');
    expect(livePrice({'price': '100'}, null), '100');
  });

  test('challenge in words', () {
    final c = {'text': 'Baila festejo', 'pot': 110, 'status': 'PENDING', 'launcher': {'username': 'ana'}};
    expect(challengeTitle(c), '@ana lanzó un reto');
    expect(challengeTitle({...c, 'status': 'ACCEPTED'}), 'Reto en curso');
    expect(challengeTitle({...c, 'status': 'DONE'}), '¡Reto cumplido!');
    expect(challengeTitle({...c, 'status': 'GAVE_UP'}), 'Reto sin cumplir: las monedas volvieron');
    final tiers = [{'viewers': 100, 'soles': 5}, {'viewers': 500, 'soles': 20}];
    expect(tierLine(tiers, 40), 'Faltan 60 mirando para ganar S/ 5');
    expect(tierLine(tiers, 120), 'Ya ganas S/ 5 · faltan 380 para S/ 20');
    expect(tierLine(tiers, 900), 'Ya ganas S/ 20');
  });

  testWidgets('launching a challenge: needs the text and enough coins', (t) async {
    await t.binding.setSurfaceSize(const Size(500, 1000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(home: Scaffold(body: LaunchForm(liveId: 'l1', host: 'eva', coins: 120, onDone: (_) {}))));
    FilledButton go() => t.widget<FilledButton>(find.byType(FilledButton));
    expect(go().onPressed, isNull);
    await t.enterText(find.byType(TextField), 'Modela la casaca');
    await t.pump();
    expect(go().onPressed, isNotNull);
    await t.tap(find.text('200'));
    await t.pump();
    expect(find.text('Te faltan 80 monedas'), findsOneWidget);
    expect(go().onPressed, isNull);
  });

  testWidgets('the host sees Accept/No; a viewer sees only who launched it', (t) async {
    final c = {'id': 'c1', 'text': 'Baila festejo', 'pot': 100, 'status': 'PENDING', 'launcher': {'username': 'ana'}, 'expiresAt': DateTime.now().add(const Duration(minutes: 2)).toIso8601String()};
    await t.pumpWidget(MaterialApp(home: Scaffold(body: ChallengeCard(challenge: c, isHost: true))));
    expect(find.text('Aceptar'), findsOneWidget);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: ChallengeCard(challenge: c, isHost: false))));
    expect(find.text('Aceptar'), findsNothing);
    expect(find.text('+10'), findsNothing); // se suma solo cuando lo aceptan
    await t.pumpWidget(MaterialApp(home: Scaffold(body: ChallengeCard(challenge: {...c, 'status': 'ACCEPTED'}, isHost: false))));
    expect(find.text('+10'), findsOneWidget);
  });
}
