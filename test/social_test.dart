import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/social.dart';
import 'package:video_compress/video_compress.dart';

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

  testWidgets('edit profile: Guardar only after a change, and a bad username is explained', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: EditProfileScreen(profile: const {'username': 'cami', 'displayName': 'Cami', 'bio': ''}, onChangePhoto: () async {}),
    ));
    TextButton save() => tester.widget<TextButton>(find.widgetWithText(TextButton, 'Guardar'));
    expect(save().onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextFormField, 'cami'), 'ca mi');
    await tester.pump();
    expect(save().onPressed, isNotNull);
    await tester.tap(find.text('Guardar'));
    await tester.pump();
    expect(find.textContaining('Entre 3 y 30'), findsOneWidget);
  });

  testWidgets('profile link: header shows the bio link, the public link drops /api/v1', (tester) async {
    expect(profileLink('cami.cocina'), endsWith('/u/cami.cocina'));
    expect(profileLink('cami'), isNot(contains('/api/v1')));
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: ProfileHeader(profile: {'username': 'cami', 'displayName': 'Cami', 'website': 'https://www.cami.pe/menu'})),
    ));
    expect(find.text('cami.pe/menu'), findsOneWidget);
  });

  test('shorts: light files go as is, heavy ones to 720p, long ones to 540p', () {
    const mb = 1024 * 1024;
    expect(shortQuality(60, 20 * mb), isNull);
    expect(shortQuality(60, 120 * mb), VideoQuality.Res1280x720Quality);
    expect(shortQuality(180, 300 * mb), VideoQuality.Res1280x720Quality);
    expect(shortQuality(181, 300 * mb), VideoQuality.Res960x540Quality);
    expect(maxShortSeconds, 300);
  });
}
