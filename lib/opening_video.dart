import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import 'l10n/language.dart';

/// Opening video (Pak D 2026-12-27): real pets gather, turn into cartoons and
/// become the Kumpaw icon. Plays over the app, which loads underneath, at most
/// once per day per device. A tap skips it. If the video can not start in
/// time it goes away by itself: it must never keep anyone out of the app.
///
/// The music plays from the start in the phone apps. Browsers refuse a video
/// that starts by itself with sound, so on the web it starts muted and the
/// speaker button turns the music on. Turning it off is remembered.
class OpeningVideo extends StatefulWidget {
  static const prefsKey = 'opening_video_day';
  static const mutedKey = 'opening_video_muted';
  static const asset = 'assets/video/opening.mp4';

  /// Same yellow as the video's own background and the launch screen.
  static const background = Color(0xFFFCC526);

  /// Longest wait for the video to be ready, and to finish once it is.
  static const startLimit = Duration(milliseconds: 2500);
  static const playLimit = Duration(seconds: 8);

  /// False shows [child] only.
  final bool play;
  final Widget child;

  /// Browsers only start a video by themselves when it is muted.
  final bool startMuted;

  /// Replaced in tests.
  final VideoPlayerController Function()? controller;
  const OpeningVideo({
    super.key,
    required this.play,
    required this.child,
    this.startMuted = kIsWeb,
    this.controller,
  });

  /// True on the first start of each day; also records that it was shown.
  static Future<bool> due({DateTime? now}) async {
    try {
      final d = now ?? DateTime.now();
      final today = '${d.year}-${d.month}-${d.day}';
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(prefsKey) == today) return false;
      return await prefs.setString(prefsKey, today);
    } catch (_) {
      return false;
    }
  }

  @override
  State<OpeningVideo> createState() => _OpeningVideoState();
}

class _OpeningVideoState extends State<OpeningVideo> {
  VideoPlayerController? video;
  Timer? limit;
  bool ready = false, leaving = false, sound = false;
  late bool gone = !widget.play;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (gone || video != null) return;
    // "Reduce motion" in the phone settings.
    if (MediaQuery.disableAnimationsOf(context)) {
      gone = true;
      return;
    }
    start();
  }

  Future<void> start() async {
    final v = video =
        widget.controller?.call() ??
        VideoPlayerController.asset(
          OpeningVideo.asset,
          // Never stop the user's own music.
          videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
        );
    limit = Timer(OpeningVideo.startLimit, leave);
    try {
      await v.initialize();
      if (!mounted || leaving) return;
      sound = !widget.startMuted && !await mutedBefore();
      if (!mounted || leaving) return;
      await v.setVolume(sound ? 1 : 0);
      if (!mounted || leaving) return;
      v.addListener(watch);
      await v.play();
      if (!mounted || leaving) return;
      limit?.cancel();
      limit = Timer(OpeningVideo.playLimit, leave);
      setState(() => ready = true);
    } catch (_) {
      leave();
    }
  }

  Future<bool> mutedBefore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(OpeningVideo.mutedKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> toggleSound() async {
    if (leaving) return;
    setState(() => sound = !sound);
    try {
      await video?.setVolume(sound ? 1 : 0);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(OpeningVideo.mutedKey, !sound);
    } catch (_) {
      // Only the preference is lost.
    }
  }

  void watch() {
    final v = video!.value;
    if (v.isCompleted || v.hasError) leave();
  }

  void leave() {
    if (!mounted || leaving) return;
    limit?.cancel();
    video?.setVolume(0).ignore();
    setState(() => leaving = true);
  }

  void remove() {
    if (!mounted || !leaving || gone) return;
    video?.removeListener(watch);
    video?.dispose();
    video = null;
    setState(() => gone = true);
  }

  @override
  void dispose() {
    limit?.cancel();
    video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      // Screen readers and the keyboard go straight to the app.
      widget.child,
      if (!gone)
        IgnorePointer(
          ignoring: leaving,
          child: AnimatedOpacity(
            opacity: leaving ? 0 : 1,
            duration: const Duration(milliseconds: 350),
            onEnd: remove,
            child: GestureDetector(
              key: const ValueKey('opening-video'),
              behavior: HitTestBehavior.opaque,
              onTap: leave,
              child: ColoredBox(
                color: OpeningVideo.background,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // In a browser the video would otherwise take the tap.
                    if (ready) IgnorePointer(child: picture()),
                    buttons(),
                  ],
                ),
              ),
            ),
          ),
        ),
    ],
  );

  /// The whole picture always fits, so no pet is cut off. Its top and bottom
  /// already end in [OpeningVideo.background]; on screens wider than the video
  /// (computers, tablets) the sides are faded into it here.
  Widget picture() => LayoutBuilder(
    builder: (context, box) {
      final v = video!;
      final ratio = v.value.aspectRatio;
      final wide = box.maxWidth > box.maxHeight * ratio + 1;
      const clear = Color(0x00FCC526), solid = OpeningVideo.background;
      return Center(
        child: AspectRatio(
          aspectRatio: ratio,
          child: Stack(
            fit: StackFit.expand,
            children: [
              VideoPlayer(v),
              if (wide)
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [solid, clear, clear, solid],
                      stops: [0, .05, .95, 1],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );

  Widget buttons() => SafeArea(
    child: Align(
      alignment: Alignment.topRight,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (ready) ...[
              Semantics(
                button: true,
                label: sound ? tr('Matikan suara') : tr('Nyalakan suara'),
                child: GestureDetector(
                  key: const ValueKey('opening-sound'),
                  behavior: HitTestBehavior.opaque,
                  onTap: toggleSound,
                  child: pill(
                    Icon(
                      sound
                          ? Icons.volume_up_rounded
                          : Icons.volume_off_rounded,
                      size: 20,
                      color: ink,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            pill(
              DefaultTextStyle(
                style: const TextStyle(
                  fontFamily: 'Nunito',
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
                child: Text(tr('Lewati')),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  static const ink = Color(0xFF4A2C1A);

  Widget pill(Widget child) => Container(
    height: 44,
    padding: const EdgeInsets.symmetric(horizontal: 16),
    decoration: BoxDecoration(
      color: ink.withValues(alpha: .2),
      borderRadius: BorderRadius.circular(22),
    ),
    child: Center(widthFactor: 1, child: child),
  );
}
