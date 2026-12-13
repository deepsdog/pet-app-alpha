import '../l10n/language.dart';

// Detailed pet profile (pedigree/stamboom, identity, basics). All optional.

Map<String, String> get petSexes => {
  'male': tr('Jantan'),
  'female': tr('Betina'),
  'unknown': tr('Tidak diketahui'),
};

class PetDetails {
  final String? registeredName,
      registry,
      registrationNumber,
      sex,
      colorMarkings;
  final String? microchipNumber, sireName, damName, temperament, titles;
  final DateTime? birthDate;
  final bool? neutered;
  final double? weightKg;
  final bool registrationPublic, microchipPublic;

  const PetDetails({
    this.registeredName,
    this.registry,
    this.registrationNumber,
    this.sex,
    this.colorMarkings,
    this.microchipNumber,
    this.sireName,
    this.damName,
    this.temperament,
    this.titles,
    this.birthDate,
    this.neutered,
    this.weightKg,
    this.registrationPublic = false,
    this.microchipPublic = false,
  });

  static String? _s(Object? v) =>
      v == null || '$v'.trim().isEmpty ? null : '$v'.trim();

  factory PetDetails.fromRow(Map<String, dynamic> r) => PetDetails(
    registeredName: _s(r['registered_name']),
    registry: _s(r['registry']),
    registrationNumber: _s(r['registration_number']),
    sex: _s(r['sex']),
    colorMarkings: _s(r['color_markings']),
    microchipNumber: _s(r['microchip_number']),
    sireName: _s(r['sire_name']),
    damName: _s(r['dam_name']),
    temperament: _s(r['temperament']),
    titles: _s(r['titles']),
    birthDate: r['birth_date'] == null
        ? null
        : DateTime.parse('${r['birth_date']}'),
    neutered: r['neutered'] as bool?,
    weightKg: (r['weight_kg'] as num?)?.toDouble(),
    registrationPublic: r['registration_public'] == true,
    microchipPublic: r['microchip_public'] == true,
  );

  Map<String, dynamic> toRow() => {
    'registered_name': registeredName,
    'registry': registry,
    'registration_number': registrationNumber,
    'registration_public': registrationPublic,
    'sex': sex,
    'birth_date': birthDate == null ? null : isoDate(birthDate!),
    'color_markings': colorMarkings,
    'microchip_number': microchipNumber,
    'microchip_public': microchipPublic,
    'sire_name': sireName,
    'dam_name': damName,
    'neutered': neutered,
    'weight_kg': weightKg,
    'temperament': temperament,
    'titles': titles,
  };

  /// Returns the first validation problem (mirrors DB constraints), or null.
  String? validate({DateTime? today}) {
    String? len(String? v, int max, String label) => v != null && v.length > max
        ? tr('{0} maks. {1} karakter', [label, max, max])
        : null;
    final now = today ?? DateTime.now();
    return len(registeredName, 100, tr('Nama stamboom')) ??
        len(registry, 50, tr('Registri')) ??
        len(registrationNumber, 50, tr('Nomor registrasi')) ??
        len(colorMarkings, 100, tr('Warna')) ??
        len(sireName, 100, tr('Nama ayah')) ??
        len(damName, 100, tr('Nama induk')) ??
        len(temperament, 200, tr('Temperamen')) ??
        len(titles, 300, tr('Gelar')) ??
        (microchipNumber != null &&
                !RegExp(r'^[0-9A-Za-z]{9,23}$').hasMatch(microchipNumber!)
            ? tr('Nomor mikrocip 9-23 huruf/angka')
            : null) ??
        (birthDate != null &&
                (birthDate!.isAfter(now) || birthDate!.isBefore(DateTime(1950)))
            ? tr('Tanggal lahir tidak valid')
            : null) ??
        (weightKg != null && (weightKg! <= 0 || weightKg! > 200)
            ? tr('Berat 0-200 kg')
            : null);
  }
}

String isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Whole years between [birth] and [today].
int ageInYears(DateTime birth, {DateTime? today}) {
  final now = today ?? DateTime.now();
  var age = now.year - birth.year;
  if (now.month < birth.month ||
      (now.month == birth.month && now.day < birth.day)) {
    age--;
  }
  return age < 0 ? 0 : age;
}

/// Display lines for a showcase, skipping empty fields; private numbers only
/// appear if the server returned them (owner opted in, or it is the owner).
List<(String, String)> detailLines(PetDetails d) => [
  if (d.registeredName != null) (tr('Nama stamboom'), d.registeredName!),
  if (d.registry != null) (tr('Registri'), d.registry!),
  if (d.registrationNumber != null)
    (tr('No. registrasi'), d.registrationNumber!),
  if (d.sex != null) (tr('Jenis kelamin'), petSexes[d.sex] ?? d.sex!),
  if (d.birthDate != null)
    (
      tr('Lahir'),
      tr('{0} ({1} th)', [isoDate(d.birthDate!), ageInYears(d.birthDate!)]),
    ),
  if (d.colorMarkings != null) (tr('Warna'), d.colorMarkings!),
  if (d.sireName != null) (tr('Ayah'), d.sireName!),
  if (d.damName != null) (tr('Induk'), d.damName!),
  if (d.neutered != null) (tr('Steril'), d.neutered! ? tr('Ya') : tr('Tidak')),
  if (d.weightKg != null) (tr('Berat'), '${d.weightKg} kg'),
  if (d.temperament != null) (tr('Temperamen'), d.temperament!),
  if (d.titles != null) (tr('Gelar'), d.titles!),
  if (d.microchipNumber != null) (tr('Mikrocip'), d.microchipNumber!),
];
