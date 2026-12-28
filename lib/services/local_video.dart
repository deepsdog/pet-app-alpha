// Plays a video that is still only on this device (upload preview).
import 'dart:typed_data';

import 'package:video_player/video_player.dart';

import 'local_video_web.dart'
    if (dart.library.io) 'local_video_io.dart'
    as impl;

class LocalVideo {
  final VideoPlayerController controller;

  /// Frees the temporary copy; call after the controller is disposed.
  final Future<void> Function() release;
  const LocalVideo(this.controller, this.release);
}

typedef LocalVideoOpener = Future<LocalVideo> Function(
  Uint8List bytes, {
  required String extension,
  required String contentType,
});

Future<LocalVideo> openLocalVideo(
  Uint8List bytes, {
  required String extension,
  required String contentType,
}) =>
    impl.openLocalVideo(bytes, extension: extension, contentType: contentType);
