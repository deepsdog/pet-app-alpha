import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/opening_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

class FakeVideo extends VideoPlayerController {
  final Future<void> Function() init;
  bool disposed = false;
  double? volume;
  FakeVideo(this.init) : super.asset('none');
  @override
  Future<void> initialize() async {
    await init();
    value = const VideoPlayerValue(
      duration: Duration(seconds: 5),
      size: Size(720, 1280),
      isInitialized: true,
    );
  }

  @override
  Future<void> setVolume(double v) async => volume = v;
  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);
  @override
  // ignore: must_call_super
  Future<void> dispose() async => disposed = true;
  void finish() => value = value.copyWith(isPlaying: false, isCompleted: true);
}

final cover = find.byKey(const ValueKey('opening-video'));

Future<void> show(
  WidgetTester t,
  FakeVideo v, {
  bool play = true,
  bool still = false,
  VoidCallback? onApp,
}) => t.pumpWidget(
  MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: still),
      child: OpeningVideo(play: play, controller: () => v, child: child!),
    ),
    home: Scaffold(
      body: Center(
        child: TextButton(onPressed: onApp ?? () {}, child: const Text('app')),
      ),
    ),
  ),
);

void main() {
  test('due once per day', () async {
    SharedPreferences.setMockInitialValues({});
    final day = DateTime(2026, 12, 27, 8);
    expect(await OpeningVideo.due(now: day), isTrue);
    expect(
      await OpeningVideo.due(now: day.add(const Duration(hours: 9))),
      isFalse,
    );
    expect(
      await OpeningVideo.due(now: day.add(const Duration(days: 1))),
      isTrue,
    );
  });

  testWidgets('plays muted and leaves when it ends', (t) async {
    final v = FakeVideo(() async {});
    await show(t, v);
    await t.pump();
    expect(cover, findsOneWidget);
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(v.volume, 0);
    v.finish();
    await t.pumpAndSettle();
    expect(cover, findsNothing);
    expect(v.disposed, isTrue);
  });

  testWidgets('a tap skips it without pressing the app below', (t) async {
    var pressed = 0;
    final v = FakeVideo(() async {});
    await show(t, v, onApp: () => pressed++);
    await t.pump();
    await t.tapAt(t.getCenter(find.byType(MaterialApp)));
    await t.pumpAndSettle();
    expect(cover, findsNothing);
    expect(pressed, 0);
    await t.tap(find.text('app'));
    expect(pressed, 1);
  });

  testWidgets('leaves when the video fails or never starts', (t) async {
    await show(t, FakeVideo(() async => throw StateError('no codec')));
    await t.pumpAndSettle();
    expect(cover, findsNothing);

    await t.pumpWidget(const SizedBox());
    await show(t, FakeVideo(() => Completer<void>().future));
    await t.pump(const Duration(seconds: 2));
    expect(cover, findsOneWidget);
    await t.pump(OpeningVideo.startLimit);
    await t.pumpAndSettle();
    expect(cover, findsNothing);
  });

  testWidgets('leaves when playback stalls', (t) async {
    await show(t, FakeVideo(() async {}));
    await t.pump();
    await t.pump(OpeningVideo.playLimit);
    await t.pumpAndSettle();
    expect(cover, findsNothing);
  });

  testWidgets('not shown when not due or with reduced motion', (t) async {
    await show(t, FakeVideo(() async {}), play: false);
    expect(cover, findsNothing);
    await t.pumpWidget(const SizedBox());
    await show(t, FakeVideo(() async {}), still: true);
    expect(cover, findsNothing);
  });
}
