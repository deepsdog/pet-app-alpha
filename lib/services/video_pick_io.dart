import 'package:image_picker/image_picker.dart';
import 'package:video_compress/video_compress.dart';

import 'video_pick.dart';
import '../l10n/language.dart';

Future<PickedVideo?> pickVideo({
  VideoProgress? onStatus,
  int maxSeconds = 30,
}) async {
  final f = await ImagePicker().pickVideo(
    source: ImageSource.gallery,
    maxDuration: Duration(seconds: maxSeconds),
  );
  if (f == null) return null;
  double? seconds;
  try {
    final info = await VideoCompress.getMediaInfo(f.path);
    final ms = info.duration;
    if (ms != null) seconds = ms / 1000;
  } catch (_) {}
  if (seconds != null && seconds > maxSeconds + 0.5) {
    throw TooLongVideo(seconds);
  }
  final thumb = await () async {
    try {
      return await VideoCompress.getByteThumbnail(f.path, quality: 70);
    } catch (_) {
      return null;
    }
  }();
  onStatus?.call(tr('Mengompres video…'));
  try {
    final out = await VideoCompress.compressVideo(
      f.path,
      quality: VideoQuality.Res960x540Quality,
      includeAudio: true,
    );
    final file = out?.file;
    if (file != null) {
      final bytes = await file.readAsBytes();
      try {
        await VideoCompress.deleteAllCache();
      } catch (_) {}
      return PickedVideo(bytes, thumb: thumb, durationS: seconds);
    }
  } catch (_) {
    // Compression not available on this device: use the original.
  }
  return PickedVideo(await f.readAsBytes(), thumb: thumb, durationS: seconds);
}
