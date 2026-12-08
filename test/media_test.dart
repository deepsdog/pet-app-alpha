import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:petaround/services/media.dart';

void main() {
  test('GPS EXIF is removed and large photos are resized', () {
    final source = img.Image(width: 4000, height: 3000);
    source.exif.gpsIfd['GPSLatitude'] = img.IfdValueRational(6, 1);
    final bytes = img.encodeJpg(source);
    expect(
      img.decodeJpg(bytes)!.exif.gpsIfd.isEmpty,
      isFalse,
      reason: 'fixture carries GPS',
    );
    final out = img.decodeJpg(preparePhoto(bytes)!)!;
    expect(out.exif.gpsIfd.isEmpty, isTrue);
    expect(out.exif.isEmpty, isTrue);
    expect(out.width, maxPhotoEdge);
    expect(out.height, 960);
  });

  test('portrait photos keep their aspect ratio', () {
    final out = img.decodeJpg(
      preparePhoto(img.encodeJpg(img.Image(width: 1500, height: 3000)))!,
    )!;
    expect(out.height, maxPhotoEdge);
    expect(out.width, 640);
  });

  test('non-images are rejected', () {
    expect(preparePhoto(Uint8List.fromList([1, 2, 3])), isNull);
  });
}
