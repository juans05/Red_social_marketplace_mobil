// ignore_for_file: depend_on_referenced_packages
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/social.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _FakeVideo extends VideoPlayerPlatform {
  bool playing = false;
  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => 1;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) =>
      Stream.value(VideoEvent(eventType: VideoEventType.initialized, duration: const Duration(seconds: 10), size: const Size(9, 16)));
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox();
  @override
  Future<void> play(int playerId) async => playing = true;
  @override
  Future<void> pause(int playerId) async => playing = false;
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Future<void> dispose(int playerId) async {}
}

void main() {
  // Sin caché en las pruebas: el plugin de almacenamiento no existe aquí.
  final asked = <String>[];
  setUp(() {
    asked.clear();
    videoFile = (url, {required download}) async {
      if (download) asked.add(url);
      return null;
    };
  });

  testWidgets('se baja por adelantado solo el siguiente, y no si es largo', (tester) async {
    VideoPlayerPlatform.instance = _FakeVideo();
    Map<String, dynamic> v(String id, int seconds) => {'id': id, 'playbackUrl': 'https://example.com/$id.mp4', 'durationSeconds': seconds, 'owner': {'username': 'ana'}};
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: VideoFeed(videos: [v('a', 10), v('b', 20), v('c', 300)]))));
    await tester.pump();
    expect(asked, ['https://example.com/b.mp4']);
    await tester.drag(find.byType(PageView), const Offset(0, -600));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(asked, ['https://example.com/b.mp4']); // el tercero dura 5 minutos
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('el video se pausa al abrir otra pantalla y sigue al volver', (tester) async {
    final video = VideoPlayerPlatform.instance = _FakeVideo();
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      home: const Scaffold(
        body: VideoPage(video: {'id': 'v', 'playbackUrl': 'https://example.com/v.mp4', 'owner': {'username': 'ana'}}, active: true, actions: false),
      ),
    ));
    // Sin pumpAndSettle: el reproductor consulta la posición con un Timer periódico.
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    await settle();
    expect(video.playing, isTrue);

    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await settle();
    expect(video.playing, isFalse);

    nav.currentState!.pop();
    await settle();
    expect(video.playing, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3)); // vence el temporizador de la vista
  });
}
