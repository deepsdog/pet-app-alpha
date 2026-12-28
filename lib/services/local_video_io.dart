import 'dart:io';
import 'dart:typed_data';

import 'package:video_player/video_player.dart';

import 'local_video.dart';

Future<LocalVideo> openLocalVideo(
  Uint8List bytes, {
  required String extension,
  required String contentType,
}) async {
  // The player needs a file; the extension tells iPhone the format.
  final dir = await Directory.systemTemp.createTemp('kumpaw-preview');
  Future<void> release() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {} // The system clears its temporary folder anyway.
  }

  try {
    final file = File('${dir.path}/video.$extension');
    await file.writeAsBytes(bytes);
    return LocalVideo(VideoPlayerController.file(file), release);
  } catch (_) {
    await release();
    rethrow;
  }
}
