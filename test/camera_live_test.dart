import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/cards/camera_card.dart';
import 'package:nspanel_app/cards/env.dart';
import 'package:nspanel_app/config/settings.dart';
import 'package:nspanel_app/ha/connection.dart';
import 'package:nspanel_app/ha/states.dart';
import 'package:nspanel_app/ui/page_scope.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'connection_test.dart' show FakeHa, st;

// a 1x1 png
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

const _hls = '/api/hls/abc/master_playlist.m3u8';

/// The player without a decoder. A new player starts at once while [starts],
/// never otherwise (a stream that does not come up); [fail] breaks one.
class FakeVideo extends VideoPlayerPlatform {
  final created = <String>[];
  final disposed = <int>[];
  final _events = <int, StreamController<VideoEvent>>{};
  int _id = 0;
  bool starts = true;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _id++;
    created.add(options.dataSource.uri ?? '');
    final events = _events[id] = StreamController<VideoEvent>();
    if (starts) {
      events.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: Duration.zero,
          size: const Size(640, 360),
        ),
      );
    }
    return id;
  }

  void fail(int id) =>
      _events[id]!.addError(PlatformException(code: 'stream', message: 'stream gone'));

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;

  @override
  Future<void> dispose(int playerId) async => disposed.add(playerId);

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const ColoredBox(color: Colors.green);
}

Future<(FakeHa, PanelEnv, HaConnection)> _ha() async {
  final fake = FakeHa({
    'camera.door': st('camera.door', 'idle', {'friendly_name': 'Front door'}),
  });
  final states = HaStates();
  final conn = HaConnection(transportFactory: () async => fake, token: 'good', states: states);
  final ready = Completer<void>();
  conn.onReady = ready.complete;
  await conn.start();
  await ready.future.timeout(const Duration(seconds: 2));
  return (
    fake,
    PanelEnv(
      states: states,
      conn: conn,
      settings: Settings(url: 'http://x', token: 't'),
    ),
    conn,
  );
}

/// VideoPlayerController.dispose finishes outside the test's fake clock.
Future<void> _letGo(WidgetTester tester) =>
    tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));

int _asks(FakeHa fake) => fake.sent.where((m) => m['type'] == 'camera/stream').length;

void main() {
  testWidgets(
    'live: a refused or broken stream falls back to stills, and tries again later and on the next visit',
    (tester) async {
      final video = FakeVideo();
      VideoPlayerPlatform.instance = video;
      final (fake, env, conn) = await _ha();
      var stills = 0;
      final shown = ValueNotifier<int>(0);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PageScope(
              index: 2,
              shown: shown,
              awake: ValueNotifier<bool>(true),
              child: CameraCard(
                config: {'entity': 'camera.door', 'height': 300, 'live': true},
                env: env,
                fetch: (_, _, _) async {
                  stills++;
                  return _png;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(_asks(fake), 0, reason: 'not on screen: no stream asked for');

      // HA refuses the stream: stills instead
      shown.value = 2;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      expect(_asks(fake), 1);
      expect(stills, 1);
      expect(find.byType(Image), findsOneWidget);

      // HA has it a little later: the card asks again by itself and plays it
      fake.streamUrl = _hls;
      await tester.pump(const Duration(seconds: 15));
      await tester.pump(const Duration(milliseconds: 10));
      expect(_asks(fake), 2);
      expect(video.created, ['http://x$_hls']);
      expect(find.byType(VideoPlayer), findsOneWidget);
      expect(find.text('Front door'), findsOneWidget);
      final playing = stills;
      await tester.pump(const Duration(seconds: 3));
      expect(stills, playing, reason: 'no stills while the stream plays');

      // the stream breaks: stills again, the player is let go
      video.fail(0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      expect(find.byType(VideoPlayer), findsNothing);
      expect(find.byType(Image), findsOneWidget);
      await _letGo(tester);
      expect(video.disposed, [0]);
      expect(stills, playing + 1);

      // swiped away and back: the stream is asked for again at once
      shown.value = 0;
      await tester.pump();
      shown.value = 2;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      expect(_asks(fake), 3);
      expect(find.byType(VideoPlayer), findsOneWidget);

      // swiped away: the player stops
      shown.value = 0;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      expect(find.byType(VideoPlayer), findsNothing);
      await _letGo(tester);
      expect(video.disposed, [0, 1]);

      await tester.pumpWidget(const SizedBox());
      unawaited(conn.dispose());
    },
  );

  testWidgets('live: a stream HA never hands out, or that never starts, gives way to stills', (
    tester,
  ) async {
    final video = FakeVideo();
    VideoPlayerPlatform.instance = video;
    final (fake, env, conn) = await _ha();
    fake.streamHangs = true;
    var stills = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CameraCard(
            config: {'entity': 'camera.door', 'height': 300, 'live': true},
            env: env,
            fetch: (_, _, _) async {
              stills++;
              return _png;
            },
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 10));
    expect(_asks(fake), 1);
    expect(find.text('Loading…'), findsOneWidget);
    expect(stills, 0);

    // HA never answers: stills after the timeout
    await tester.pump(const Duration(seconds: 15));
    await tester.pump(const Duration(milliseconds: 10));
    expect(stills, 1);
    expect(find.byType(Image), findsOneWidget);

    // next try: HA hands out a URL, but the player never starts
    fake.streamHangs = false;
    fake.streamUrl = _hls;
    video.starts = false;
    await tester.pump(const Duration(seconds: 15));
    await tester.pump(const Duration(milliseconds: 10));
    expect(_asks(fake), 2);
    expect(video.created.length, 1);
    final starting = stills;
    expect(find.byType(Image), findsOneWidget, reason: 'the last still stays up while it starts');

    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(milliseconds: 10));
    await _letGo(tester);
    expect(video.disposed, [0], reason: 'a player that never started is let go');
    expect(stills, greaterThan(starting));
    expect(find.byType(VideoPlayer), findsNothing);

    await tester.pumpWidget(const SizedBox());
    unawaited(conn.dispose());
  });
}
