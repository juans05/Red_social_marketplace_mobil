import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/social.dart';

void main() {
  testWidgets('a copyright report can only be sent after both declarations are checked', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 2000)); // el formulario completo a la vista
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: ReportScreen(videoId: 'v1', reason: 'COPYRIGHT')));
    FilledButton send() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enviar denuncia'));
    expect(send().onPressed, isNull);
    await tester.tap(find.textContaining('Soy el titular'));
    await tester.pump();
    expect(send().onPressed, isNull);
    await tester.tap(find.textContaining('Declaro de buena fe'));
    await tester.pump();
    expect(send().onPressed, isNotNull);
  });

  testWidgets('other report reasons need no claim data', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ReportScreen(videoId: 'v1', reason: 'SPAM')));
    expect(find.textContaining('titular'), findsNothing);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enviar denuncia')).onPressed, isNotNull);
  });

  testWidgets('video status is shown as text, not only color', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Row(children: [StatusChip(status: 'PENDING_REVIEW'), StatusChip(status: 'REJECTED')]))));
    expect(find.text('En revisión'), findsOneWidget);
    expect(find.text('Rechazado'), findsOneWidget);
  });
}
