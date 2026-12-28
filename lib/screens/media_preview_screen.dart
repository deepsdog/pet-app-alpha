// Pratinjau: play the video, or see the whole photo, before publishing
// (Pak D 2026-12-28).
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../l10n/language.dart';
import '../services/local_video.dart';
import '../services/pet_posts.dart';

/// A ready video: tap to play or pause, drag the bar to seek.
class VideoSurface extends StatelessWidget {
  final VideoPlayerController controller;
  const VideoSurface(this.controller, {super.key});

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: controller.value.aspectRatio == 0
        ? 1
        : controller.value.aspectRatio,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () =>
          controller.value.isPlaying ? controller.pause() : controller.play(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // In a browser the video element would otherwise take the tap.
          IgnorePointer(child: VideoPlayer(controller)),
          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: controller,
            builder: (_, v, _) => v.isPlaying
                ? const SizedBox.shrink()
                : Center(
                    child: Icon(
                      Icons.play_circle_fill_rounded,
                      size: 72,
                      color: Colors.white,
                      semanticLabel: tr('Putar video'),
                    ),
                  ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: VideoProgressIndicator(controller, allowScrubbing: true),
          ),
        ],
      ),
    ),
  );
}

/// Shows exactly the file that will be uploaded. Nothing is sent from here.
class MediaPreviewScreen extends StatefulWidget {
  final PreparedMedia media;
  final String caption;
  final LocalVideoOpener openVideo;
  const MediaPreviewScreen({
    super.key,
    required this.media,
    this.caption = '',
    this.openVideo = openLocalVideo,
  });
  @override
  State<MediaPreviewScreen> createState() => _MediaPreviewScreenState();
}

class _MediaPreviewScreenState extends State<MediaPreviewScreen> {
  LocalVideo? video;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    if (widget.media.isVideo) start();
  }

  Future<void> start() async {
    LocalVideo? v;
    try {
      v = await widget.openVideo(
        widget.media.bytes,
        extension: widget.media.extension,
        contentType: widget.media.contentType,
      );
      await v.controller.initialize();
      await v.controller.setLooping(true);
      if (!mounted) return await close(v);
      setState(() => video = v);
    } catch (_) {
      if (v != null) await close(v);
      if (mounted) setState(() => failed = true);
      return;
    }
    try {
      await v.controller.play();
    } catch (_) {} // A browser may refuse autoplay; the play button remains.
  }

  static Future<void> close(LocalVideo v) async {
    await v.controller.dispose();
    await v.release();
  }

  @override
  void dispose() {
    final v = video;
    if (v != null) close(v);
    super.dispose();
  }

  Widget content() {
    if (!widget.media.isVideo) {
      return InteractiveViewer(
        child: Center(child: Image.memory(widget.media.bytes)),
      );
    }
    final v = video;
    if (v != null) return Center(child: VideoSurface(v.controller));
    return Center(
      child: failed
          ? Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                tr(
                  'Video tidak bisa diputar di perangkat ini. Anda tetap bisa menerbitkannya.',
                ),
                textAlign: TextAlign.center,
              ),
            )
          : const CircularProgressIndicator(),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Pratinjau'))),
    body: SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: content()),
          if (widget.caption.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Text(
                widget.caption.trim(),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    ),
  );
}
