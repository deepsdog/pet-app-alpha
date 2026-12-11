// MP4 / MOV helpers for pet video posts (0.6.1). Pure Dart, so they run the
// same on Android, iOS and the web.
import 'dart:convert' show ascii;
import 'dart:typed_data';

/// Basic facts read from an MP4/MOV header.
class Mp4Info {
  /// Length in seconds, or null if the header has no duration.
  final double? durationS;

  /// True for QuickTime (.mov) files, false for MP4.
  final bool quicktime;
  const Mp4Info({required this.durationS, required this.quicktime});

  String get contentType => quicktime ? 'video/quicktime' : 'video/mp4';
  String get extension => quicktime ? 'mov' : 'mp4';
}

class _Box {
  final String type;
  final int start, contentStart, end;
  const _Box(this.type, this.start, this.contentStart, this.end);
}

int _u32(Uint8List b, int o) =>
    (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

int _u64(Uint8List b, int o) => _u32(b, o) * 4294967296 + _u32(b, o + 4);

/// Boxes directly inside [from, to). Stops at the first malformed box.
List<_Box> _boxes(Uint8List b, int from, int to) {
  final out = <_Box>[];
  var o = from;
  while (o + 8 <= to) {
    var size = _u32(b, o);
    var header = 8;
    if (size == 1) {
      if (o + 16 > to) break;
      size = _u64(b, o + 8);
      header = 16;
    } else if (size == 0) {
      size = to - o;
    }
    if (size < header || o + size > to) break;
    out.add(
      _Box(
        ascii.decode(b.sublist(o + 4, o + 8), allowInvalid: true),
        o,
        o + header,
        o + size,
      ),
    );
    o += size;
  }
  return out;
}

/// True if [bytes] start like an MP4/MOV file ("ftyp" box).
bool looksLikeMp4(Uint8List bytes) =>
    bytes.length >= 12 &&
    bytes[4] == 0x66 && // f
    bytes[5] == 0x74 && // t
    bytes[6] == 0x79 && // y
    bytes[7] == 0x70; // p

/// Reads type and duration; null if this is not an MP4/MOV file.
Mp4Info? inspectMp4(Uint8List bytes) {
  if (!looksLikeMp4(bytes)) return null;
  final brand = ascii.decode(bytes.sublist(8, 12), allowInvalid: true);
  final top = _boxes(bytes, 0, bytes.length);
  double? duration;
  for (final moov in top.where((x) => x.type == 'moov')) {
    for (final mvhd in _boxes(
      bytes,
      moov.contentStart,
      moov.end,
    ).where((x) => x.type == 'mvhd')) {
      final c = mvhd.contentStart;
      final version = bytes[c];
      int timescale, units;
      if (version == 1 && c + 32 <= mvhd.end) {
        timescale = _u32(bytes, c + 20);
        units = _u64(bytes, c + 24);
      } else if (c + 20 <= mvhd.end) {
        timescale = _u32(bytes, c + 12);
        units = _u32(bytes, c + 16);
      } else {
        continue;
      }
      if (timescale > 0) duration = units / timescale;
    }
  }
  return Mp4Info(durationS: duration, quicktime: brand == 'qt  ');
}

const _metaBoxes = {'udta', 'meta', 'uuid', 'XMP_'};

/// Returns a copy of the video with the metadata boxes (udta, meta, uuid)
/// blanked out: renamed to "free" and filled with zeros. These boxes hold the
/// recording place (GPS, e.g. ©xyz or com.apple.quicktime.location.ISO6709),
/// the phone model and the date. Box sizes stay the same, so the sample
/// offsets in the file stay valid and the video plays as before.
/// [removed] receives the number of boxes blanked.
Uint8List stripMp4Metadata(Uint8List bytes, {void Function(int)? removed}) {
  final out = Uint8List.fromList(bytes);
  var count = 0;
  void blank(_Box x) {
    out.setRange(x.start + 4, x.start + 8, ascii.encode('free'));
    out.fillRange(x.contentStart, x.end, 0);
    count++;
  }

  void walk(int from, int to, int depth) {
    for (final x in _boxes(out, from, to)) {
      if (_metaBoxes.contains(x.type)) {
        blank(x);
      } else if (depth < 3 && (x.type == 'moov' || x.type == 'trak')) {
        walk(x.contentStart, x.end, depth + 1);
      }
    }
  }

  if (looksLikeMp4(out)) walk(0, out.length, 0);
  removed?.call(count);
  return out;
}

/// "0:12" style label for a video length.
String durationLabel(num? seconds) {
  if (seconds == null) return '';
  final s = seconds.round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// "6,2 MB" style label.
String sizeLabel(int bytes) {
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  return '${(bytes / 1048576).toStringAsFixed(1).replaceAll('.', ',')} MB';
}
