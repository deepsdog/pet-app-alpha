import 'dart:js_interop';
import 'dart:typed_data';

import 'package:video_player/video_player.dart';
import 'package:web/web.dart' as web;

import 'local_video.dart';

Future<LocalVideo> openLocalVideo(
  Uint8List bytes, {
  required String extension,
  required String contentType,
}) async {
  final url = web.URL.createObjectURL(
    web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: contentType)),
  );
  return LocalVideo(
    VideoPlayerController.networkUrl(Uri.parse(url)),
    () async => web.URL.revokeObjectURL(url),
  );
}
