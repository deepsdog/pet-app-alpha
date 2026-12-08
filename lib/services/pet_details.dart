// Detailed pet profile (pedigree/stamboom, identity, basics). All optional.

const petSexes = {
  'male': 'Jantan / Male',
  'female': 'Betina / Female',
  'unknown': 'Tidak diketahui / Unknown',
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
        ? '$label maks. $max karakter / max $max characters'
        : null;
    final now = today ?? DateTime.now();
    return len(registeredName, 100, 'Nama stamboom') ??
        len(registry, 50, 'Registri') ??
        len(registrationNumber, 50, 'Nomor registrasi') ??
        len(colorMarkings, 100, 'Warna') ??
        len(sireName, 100, 'Nama ayah') ??
        len(damName, 100, 'Nama induk') ??
        len(temperament, 200, 'Temperamen') ??
        len(titles, 300, 'Gelar') ??
        (microchipNumber != null &&
                !RegExp(r'^[0-9A-Za-z]{9,23}$').hasMatch(microchipNumber!)
            ? 'Nomor mikrocip 9-23 huruf/angka / Microchip 9-23 letters/digits'
            : null) ??
        (birthDate != null &&
                (birthDate!.isAfter(now) || birthDate!.isBefore(DateTime(1950)))
            ? 'Tanggal lahir tidak valid / Invalid birth date'
            : null) ??
        (weightKg != null && (weightKg! <= 0 || weightKg! > 200)
            ? 'Berat 0-200 kg / Weight 0-200 kg'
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
  if (d.registeredName != null)
    ('Nama stamboom / Registered name', d.registeredName!),
  if (d.registry != null) ('Registri / Registry', d.registry!),
  if (d.registrationNumber != null)
    ('No. registrasi / Reg. no.', d.registrationNumber!),
  if (d.sex != null) ('Jenis kelamin / Sex', petSexes[d.sex] ?? d.sex!),
  if (d.birthDate != null)
    (
      'Lahir / Born',
      '${isoDate(d.birthDate!)} (${ageInYears(d.birthDate!)} th)',
    ),
  if (d.colorMarkings != null) ('Warna / Color', d.colorMarkings!),
  if (d.sireName != null) ('Ayah / Sire', d.sireName!),
  if (d.damName != null) ('Induk / Dam', d.damName!),
  if (d.neutered != null)
    ('Steril / Neutered', d.neutered! ? 'Ya / Yes' : 'Tidak / No'),
  if (d.weightKg != null) ('Berat / Weight', '${d.weightKg} kg'),
  if (d.temperament != null) ('Temperamen / Temperament', d.temperament!),
  if (d.titles != null) ('Gelar / Titles', d.titles!),
  if (d.microchipNumber != null) ('Mikrocip / Microchip', d.microchipNumber!),
];
