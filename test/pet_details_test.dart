import 'package:flutter_test/flutter_test.dart';
import 'package:petaround/services/pet_details.dart';

void main() {
  final today = DateTime(2026, 12, 8);
  test('valid pedigree details pass', () {
    final d = PetDetails(
      registeredName: 'Milo von Kemang Golden',
      registry: 'PERKIN',
      microchipNumber: '360098765432109',
      birthDate: DateTime(2022, 3, 1),
      weightKg: 31.5,
    );
    expect(d.validate(today: today), isNull);
  });

  test('invalid values are rejected like the database does', () {
    expect(
      PetDetails(birthDate: DateTime(2027)).validate(today: today),
      isNotNull,
    );
    expect(const PetDetails(weightKg: 0).validate(today: today), isNotNull);
    expect(
      const PetDetails(microchipNumber: '12; drop').validate(today: today),
      isNotNull,
    );
    expect(
      PetDetails(registeredName: 'x' * 101).validate(today: today),
      isNotNull,
    );
  });

  test('private numbers default to hidden', () {
    final row = const PetDetails(microchipNumber: '360098765432109').toRow();
    expect(row['microchip_public'], isFalse);
    expect(row['registration_public'], isFalse);
  });

  test('age is computed from birth date', () {
    expect(ageInYears(DateTime(2022, 12, 9), today: today), 3);
    expect(ageInYears(DateTime(2022, 12, 8), today: today), 4);
  });

  test('showcase lines skip empty fields', () {
    final lines = detailLines(
      const PetDetails(registeredName: 'Milo', neutered: true),
    );
    expect(lines.length, 2);
  });
}
