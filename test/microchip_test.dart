// Pet microchip: parsing reader output and writing it to the pet's profile.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/services/microchip.dart';
import 'package:kumpaw/services/pet_details.dart';

import 'connected_test.dart' show FakeBackend;

const chip = '360098765432109';

class ChipBackend extends FakeBackend {
  final String? existing;
  ChipBackend([this.existing]);
  @override
  Future<PetDetails> petDetails(String petId) async =>
      PetDetails(registeredName: 'Milo K', microchipNumber: existing);
  Iterable<String> get chipCalls => calls.where((c) => c.startsWith('chip:'));
}

Future<void> openSheet(WidgetTester tester, ChipBackend api) async {
  await tester.pumpWidget(
    MaterialApp(
      home: PetEditorScreen(
        backend: api,
        picker: () async => null,
        petId: 'p9',
        name: 'Milo',
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('scan-chip')));
  await tester.pumpAndSettle();
}

final input = find.byKey(const Key('chip-input'));

void main() {
  test('reader formats give the same 15 digits', () {
    for (final raw in [
      chip,
      ' 360 098765432109\r\n',
      '360-098-765-432-109',
      '$chip\n$chip',
    ]) {
      final r = parseChip(raw);
      expect(r.number, chip, reason: raw);
      expect(r.iso, isTrue);
    }
  });

  test('incomplete, test and impossible numbers are refused', () {
    for (final raw in [
      '',
      '36009876',
      '36009876543210', // 14 digits
      'A0000000$chip',
      '${chip}360098765432108', // two different chips
      '999000000000001', // test transponder
      '000098765432109',
      '360274877906944', // above 38 bits
    ]) {
      expect(parseChip(raw).number, isNull, reason: raw);
      expect(parseChip(raw).error, isNotNull, reason: raw);
    }
    expect(parseChip('360274877906943').number, isNotNull);
  });

  test('older short chips are accepted but flagged', () {
    final r = parseChip('0a1b2c3d4e');
    expect(r.number, '0A1B2C3D4E');
    expect(r.iso, isFalse);
  });

  testWidgets('a scan without Enter is written to the profile directly', (
    tester,
  ) async {
    final api = ChipBackend();
    await openSheet(tester, api);
    await tester.enterText(input, chip);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(api.chipCalls, ['chip:p9:$chip']);
    expect(input, findsNothing);
    expect(find.textContaining('tersimpan di profil Milo'), findsOneWidget);
    expect(api.savedDetails, isNull); // the rest of the form is untouched
  });

  testWidgets('a scan ending with Enter is saved once', (tester) async {
    final api = ChipBackend();
    await openSheet(tester, api);
    await tester.enterText(input, chip);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(api.chipCalls, ['chip:p9:$chip']);
  });

  testWidgets('slow manual typing waits for the button', (tester) async {
    final api = ChipBackend();
    await openSheet(tester, api);
    await tester.enterText(input, '360');
    await tester.pump(const Duration(seconds: 3));
    await tester.enterText(input, chip);
    await tester.pump(const Duration(seconds: 3));
    expect(api.chipCalls, isEmpty);
    await tester.tap(find.text('Simpan ke profil'));
    await tester.pumpAndSettle();
    expect(api.chipCalls, ['chip:p9:$chip']);
  });

  testWidgets('a bad scan shows an error and can be repeated', (tester) async {
    final api = ChipBackend();
    await openSheet(tester, api);
    await tester.enterText(input, '999000000000001');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.textContaining('bukan nomor mikrocip'), findsOneWidget);
    expect(api.chipCalls, isEmpty);
    await tester.enterText(input, chip);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(api.chipCalls, ['chip:p9:$chip']);
  });

  testWidgets('an existing number is only replaced after confirmation', (
    tester,
  ) async {
    final api = ChipBackend('360000000000001');
    await openSheet(tester, api);
    Future<void> scan() async {
      await tester.enterText(input, chip);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
    }

    await scan();
    expect(find.textContaining('360000000000001'), findsOneWidget);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(api.chipCalls, isEmpty);

    await tester.tap(find.byKey(const Key('scan-chip')));
    await tester.pumpAndSettle();
    await scan();
    await tester.tap(find.widgetWithText(FilledButton, 'Simpan').last);
    await tester.pumpAndSettle();
    expect(api.chipCalls, ['chip:p9:$chip']);
  });
}
