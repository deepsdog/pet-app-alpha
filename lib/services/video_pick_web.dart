import 'package:image_picker/image_picker.dart';

import 'video_pick.dart';
import '../l10n/language.dart';

Future<PickedVideo?> pickVideo({
  VideoProgress? onStatus,
  int maxSeconds = 30,
}) async {
  final f = await ImagePicker().pickVideo(source: ImageSource.gallery);
  if (f == null) return null;
  onStatus?.call(tr('Membaca video…'));
  return PickedVideo(await f.readAsBytes());
}
