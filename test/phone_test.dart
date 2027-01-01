import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/community_screens.dart';
import 'package:kumpaw/screens/phone_verify_screen.dart';
import 'package:kumpaw/services/community.dart';
import 'package:kumpaw/services/phone.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'community_test.dart' show host;
import 'connected_test.dart' show FakeBackend;

class FakePhone implements PhoneBackend {
  bool available;
  String? masked;
  ClaimState claim = ClaimState.none;
  Object? failStart;
  final calls = <String>[];
  FakePhone({this.available = true, this.masked});
  @override
  Future<PhoneStatus> status() async =>
      PhoneStatus(available: available, masked: masked, claim: claim);
  @override
  Future<PhoneClaim> start() async {
    calls.add('start');
    if (failStart != null) throw failStart!;
    claim = ClaimState.waiting;
    return const PhoneClaim(
      receiver: '6281100000000',
      message: 'Akun SAYA SENDIRI. Kode: AAAAA-11111.',
    );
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
    await tester.tap(find.byKey(const ValueKey('verify-phone')));
    await tester.pumpAndSettle();
    expect(phone.calls, ['start']);
    expect(find.textContaining('SAYA SENDIRI'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone-whatsapp')), findsOneWidget);

    phone
      ..claim = ClaimState.done
      ..masked = '+62812••••890';
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('+62812••••890'), findsOneWidget);
    expect(find.textContaining('Nyalakan'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('remove-phone')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Hapus'));
    await tester.pumpAndSettle();
    expect(phone.calls.last, 'remove');
    expect(find.text('Belum diverifikasi'), findsOneWidget);
  });

  Future<List<Uri>> screen(
    WidgetTester tester,
    FakePhone phone, {
    bool opens = true,
  }) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: PhoneVerifyScreen(
          phone: phone,
          open: (u) async {
            opened.add(u);
            return opens;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('WhatsApp opens with the exact message, then the screen waits', (
    tester,
  ) async {
    final opened = await screen(tester, FakePhone());
    expect(find.text('Menunggu pesan Anda...'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('phone-whatsapp')));
    await tester.pump();
    expect(opened.single.host, 'wa.me');
    expect(opened.single.path, '/6281100000000');
    expect(
      opened.single.queryParameters['text'],
      'Akun SAYA SENDIRI. Kode: AAAAA-11111.',
    );
    expect(find.text('Menunggu pesan Anda...'), findsOneWidget);
  });

  testWidgets('WhatsApp missing: the message can be sent by hand', (
    tester,
  ) async {
    await screen(tester, FakePhone(), opens: false);
    await tester.tap(find.byKey(const ValueKey('phone-whatsapp')));
    await tester.pumpAndSettle();
    expect(find.textContaining('tidak dapat dibuka'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone-copy')), findsOneWidget);
  });

  testWidgets('each problem is explained; an expired code can be renewed', (
    tester,
  ) async {
    final phone = FakePhone();
    await screen(tester, phone);
    for (final (state, text) in [
      (ClaimState.hidden, 'username'),
      (ClaimState.edited, 'tanpa mengubah'),
      (ClaimState.foreign, '+62'),
      (ClaimState.limit, 'besok'),
      (ClaimState.expired, 'kedaluwarsa'),
    ]) {
      phone.claim = state;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('phone-problem')),
          matching: find.textContaining(text),
          matchRoot: true,
        ),
        findsOneWidget,
        reason: state.name,
      );
    }
    expect(find.byKey(const ValueKey('phone-whatsapp')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('phone-new-code')));
    await tester.pumpAndSettle();
    expect(phone.calls, ['start', 'start']);
    expect(find.byKey(const ValueKey('phone-problem')), findsNothing);
  });

  testWidgets('a server refusal is shown in the chosen language', (
    tester,
  ) async {
    await screen(
      tester,
      FakePhone()
        ..failStart = const PostgrestException(
          message: 'Account not eligible / Akun belum memenuhi syarat',
          code: 'P0001',
        ),
    );
    expect(find.text('Akun belum memenuhi syarat'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone-new-code')), findsOneWidget);
  });
}
