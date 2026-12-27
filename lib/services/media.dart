import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Longest edge of uploaded photos, in pixels.
const maxPhotoEdge = 1280;

/// Re-encodes a photo for upload: applies the camera orientation, shrinks it
/// to [maxPhotoEdge], and removes ALL metadata (EXIF, including GPS
/// coordinates that could reveal a home address). Returns null if the bytes
/// are not a supported image.
Uint8List? preparePhoto(Uint8List bytes, {int maxEdge = maxPhotoEdge}) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  var out = img.bakeOrientation(decoded);
  if (out.width > maxEdge || out.height > maxEdge) {
    out = out.width >= out.height
        ? img.copyResize(out, width: maxEdge)
        : img.copyResize(out, height: maxEdge);
  }
  if (out.hasAlpha) {
    // JPEG has no transparency: put logos and cut-outs on white, not black.
    final white = img.Image(width: out.width, height: out.height)
      ..clear(img.ColorRgb8(255, 255, 255));
    out = img.compositeImage(white, out);
  }
  out.exif = img.ExifData();
  out.iccProfile = null;
  out.textData = null;
  return img.encodeJpg(out, quality: 85);
}
