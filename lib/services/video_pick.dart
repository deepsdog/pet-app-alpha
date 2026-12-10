// Picks a video from the gallery. On Android/iOS the video is first
// compressed to ~960x540 (keeps uploads small for the Supabase Free plan)
// and a cover image is made; on the web the file is used as is.
import 'dart:typed_data';

import 'video_pick_web.dart' if (dart.library.io) 'video_pick_io.dart' as impl;

class PickedVideo {
  final Uint8List bytes;
  final Uint8List? thumb;
  final double? durationS; // from the device, if known before compression
  const PickedVideo(this.bytes, {this.thumb, this.durationS});
}

/// Called with a short Indonesian status while the video is being prepared.
typedef VideoProgress = void Function(String status);

/// Returns the chosen video, or null if cancelled. Throws [TooLongVideo]
/// when the device already knows the video is longer than [maxSeconds].
typedef VideoPicker = Future<PickedVideo?> Function({
  VideoProgress? onStatus,
  int maxSeconds,
});

Future<PickedVideo?> pickVideo({
  VideoProgress? onStatus,
  int maxSeconds = 30,
}) => impl.pickVideo(onStatus: onStatus, maxSeconds: maxSeconds);

class TooLongVideo implements Exception {
  final double seconds;
  const TooLongVideo(this.seconds);
}
