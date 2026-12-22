import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/community_screens.dart';
import 'package:kumpaw/services/community.dart';
import 'package:kumpaw/services/phone.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;

import 'community_test.dart' show host;
import 'connected_test.dart' show FakeBackend;

class FakePhone implements PhoneBackend {
  bool available;
  String? masked;
  Object? failRequest, failVerify;
  final calls = <String>[];
  FakePhone({this.available = true, this.masked});
  @override
  Future<PhoneStatus> status() async =>
      PhoneStatus(available: available, masked: masked);
  @override
  Future<void> requestCode(String phone) async {
    calls.add('request:$phone');
    if (failRequest != null) throw failRequest!;
  }

  @override
  Future<void> verify(String phone, String code) async {
    calls.add('verify:$phone:$code');
    if (failVerify != null) throw failVerify!;
    masked = '+62812••••890';
  }

  @override
  Future<void> remove() async {
    calls.add('remove');
    masked = null;
  }
}

void main() {
  Future<FakeBackend> open(WidgetTester tester, FakePhone phone) async {
    final api = FakeBackend()..phone = phone;
    await tester.pumpWidget(
      host(
        FindFriendsCard(
          backend: api,
          contactsSupported: true,
          contactReader: () async =>
              (emails: ['sari@mail.com'], phones: ['0812 3456 7890']),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return api;
  }

  Future<void> sendTo(WidgetTester tester, String number) async {
    await tester.tap(find.byKey(const ValueKey('verify-phone')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('phone-number')), number);
    await tester.tap(find.byKey(const ValueKey('phone-send')));
    await tester.pumpAndSettle();
  }

  test('only Indonesian mobile numbers are accepted', () {
    expect(indonesianMobile('0812-3456-7890'), '6281234567890');
    expect(indonesianMobile('+62 812 3456 7890'), '6281234567890');
    for (final v in ['021 1234567', '+1 415 555 0100', '0812', '']) {
      expect(indonesianMobile(v), isNull, reason: v);
    }
  });

  testWidgets('switched off: hidden, no phone search, no phone hashes', (
    tester,
  ) async {
    final api = await open(tester, FakePhone(available: false));
    expect(find.byKey(const ValueKey('my-phone')), findsNothing);
    expect(find.text('Email teman'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('friend-query')),
      '081234567890',
    );
    await tester.tap(find.byTooltip('Cari'));
    await tester.pumpAndSettle();
    expect(find.textContaining('belum aktif'), findsOneWidget);
    expect(api.calls, isNot(contains('findContact')));

    await tester.tap(find.byKey(const ValueKey('sync-contacts')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Setuju'));
    await tester.pumpAndSettle();
    expect(api.lastHashes, [contactHash('sari@mail.com')]);
  });

  testWidgets('verify, see the masked number, then remove it', (tester) async {
    final phone = FakePhone();
    await open(tester, phone);
    await sendTo(tester, '021 1234567');
    expect(phone.calls, isEmpty, reason: 'invalid number costs nothing');
    await tester.enterText(
      find.byKey(const ValueKey('phone-number')),
      '0812 3456 7890',
    );
    await tester.tap(find.byKey(const ValueKey('phone-send')));
    await tester.pumpAndSettle();
    expect(phone.calls, ['request:6281234567890']);

    final resend = find.byKey(const ValueKey('phone-resend'));
    expect(tester.widget<TextButton>(resend).onPressed, isNull);
    for (var i = 0; i < 61; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(tester.widget<TextButton>(resend).onPressed, isNotNull);

    phone.failVerify = const AuthException('bad', code: 'otp_expired');
    await tester.enterText(find.byKey(const ValueKey('phone-code')), '111111');
    await tester.tap(find.byKey(const ValueKey('phone-verify')));
    await tester.pumpAndSettle();
    expect(find.text('Kode salah atau sudah kedaluwarsa.'), findsOneWidget);

    phone.failVerify = null;
    await tester.enterText(find.byKey(const ValueKey('phone-code')), '123456');
    await tester.tap(find.byKey(const ValueKey('phone-verify')));
    await tester.pumpAndSettle();
    expect(phone.calls.last, 'verify:6281234567890:123456');
    expect(find.text('+62812••••890'), findsOneWidget);
    expect(find.textContaining('Nyalakan'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('remove-phone')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Hapus'));
    await tester.pumpAndSettle();
    expect(phone.calls.last, 'remove');
    expect(find.text('Belum diverifikasi'), findsOneWidget);
  });

  testWidgets('a server refusal is shown in the chosen language', (
    tester,
  ) async {
    final phone = FakePhone()
      ..failRequest = const AuthException(
        'Code limit reached, try again tomorrow / Batas kode tercapai, coba lagi besok',
      );
    await open(tester, phone);
    await sendTo(tester, '081234567890');
    expect(find.text('Batas kode tercapai, coba lagi besok'), findsOneWidget);
  });
}
