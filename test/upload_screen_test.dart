import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/social.dart';

void main() {
  void small(WidgetTester t) {
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets('Subir: se elige Video o Short antes del archivo', (t) async {
    small(t);
    await t.pumpWidget(const MaterialApp(home: UploadScreen(kind: 'video')));
    expect(find.text('Video'), findsOneWidget);
    expect(find.text('Short'), findsOneWidget);
    expect(find.text('Elegir video'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('Nuevo video: no publica sin declarar los derechos', (t) async {
    small(t);
    await t.pumpWidget(const MaterialApp(home: NewShortScreen(path: 'x.mp4', seconds: 10, bytes: 100, kind: 'video')));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('No tiene música ajena'));
    await t.pump(const Duration(milliseconds: 400));
    FilledButton publish() => t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Publicar'));
    expect(find.text('Cambiar video'), findsOneWidget);
    expect(publish().onPressed, isNull);
    await t.tap(find.byType(CheckboxListTile));
    await t.pump();
    expect(publish().onPressed, isNotNull);
    expect(t.takeException(), isNull);
  });
}
