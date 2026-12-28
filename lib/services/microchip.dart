import '../l10n/language.dart';

// Pet microchips (ISO 11784/11785, 134.2 kHz) cannot be read by the phone
// itself: NFC works at 13.56 MHz. Readers that act as a keyboard (Bluetooth or
// USB HID) type the number into the focused text field; this parses that text.

/// Result of reading a chip number: either [number] or [error] is set.
class ChipReading {
  final String? number, error;

  /// 15-digit ISO number. False for older 9-10 character chips, which look
  /// the same as a cut-off reading, so the owner has to confirm them.
  final bool iso;
  const ChipReading.ok(String this.number, {required this.iso}) : error = null;
  const ChipReading.fail(String this.error) : number = null, iso = false;
}

/// Largest animal ID ISO 11784 can hold (38 bits).
const _maxAnimalId = 274877906943;

/// Readers separate the digits differently: "360 098765432109", "360-0987…".
String stripChipSeparators(String raw) =>
    raw.replaceAll(RegExp(r'[\s\-.:_]'), '').toUpperCase();

ChipReading parseChip(String raw) {
  var s = stripChipSeparators(raw);
  // The same chip scanned two or more times before the field was read.
  if (RegExp(r'^(\d{15})\1+$').hasMatch(s)) s = s.substring(0, 15);
  if (RegExp(r'^\d{15}$').hasMatch(s)) {
    final code = int.parse(s.substring(0, 3));
    final animal = int.parse(s.substring(3));
    // 999 is reserved for test transponders.
    if (code == 0 || code == 999 || animal > _maxAnimalId) {
      return ChipReading.fail(
        tr('Nomor ini bukan nomor mikrocip yang sah. Pindai sekali lagi.'),
      );
    }
    return ChipReading.ok(s, iso: true);
  }
  if (RegExp(r'^[0-9A-Z]{9,10}$').hasMatch(s)) {
    return ChipReading.ok(s, iso: false);
  }
  return ChipReading.fail(
    tr('Nomor tidak terbaca utuh. Mikrocip standar berisi 15 angka.'),
  );
}
