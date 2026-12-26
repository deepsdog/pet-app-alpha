import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/payout_screens.dart';
import 'package:kumpaw/services/payout.dart';

class FakePayouts implements PayoutBackend {
  PayoutOverview overview;
  List<AdminPayoutAccount> accounts;
  final calls = <String>[];
  FakePayouts(this.overview, [this.accounts = const []]);
  @override
  Future<PayoutOverview> mine() async => overview;
  @override
  Future<void> submit(String merchantId, PayoutForm f) async => calls.add(
    'submit:$merchantId:${f.bankName}:${f.accountNumber}:${f.holderName}:${f.holderType}',
  );
  @override
  Future<void> remove(String merchantId) async =>
      calls.add('remove:$merchantId');
  @override
  Future<List<AdminPayoutAccount>> adminAccounts() async => accounts;
  @override
  Future<void> review(
    AdminPayoutAccount a, {
    String? settlementId,
    String? note,
  }) async =>
      calls.add('review:${a.merchantId}:${a.submittedAt}:$settlementId:$note');
}

const clinic = PayoutBusiness(merchantId: 'm1', name: 'Klinik Sehat');

Future<void> pump(WidgetTester tester, FakePayouts p) async {
  tester.view.physicalSize = const Size(390 * 3, 1400 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: PayoutSection(payouts: p)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('hidden while the form is closed', (tester) async {
    await pump(tester, FakePayouts(const PayoutOverview(businesses: [clinic])));
    expect(find.byType(ListTile), findsNothing);
    expect(find.text('Terima pembayaran'), findsNothing);
  });

  testWidgets('owner fills in the form; mistakes are caught first', (
    tester,
  ) async {
    final p = FakePayouts(
      const PayoutOverview(open: true, businesses: [clinic]),
    );
    await pump(tester, p);
    await tester.tap(find.byKey(const ValueKey('payout-m1')));
    await tester.pumpAndSettle();
    final send = find.byKey(const Key('payout-send'));
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(find.text('Pilih atau isi nama bank.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('payout-bank')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('BCA').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('payout-number')),
      '1234567890',
    );
    await tester.enterText(find.byKey(const Key('payout-holder')), 'PT SEHAT');
    await tester.tap(find.byKey(const Key('payout-company')));
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(find.textContaining('Centang persetujuan'), findsOneWidget);
    expect(p.calls, isEmpty);
    await tester.tap(find.byKey(const Key('payout-consent')));
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(p.calls, ['submit:m1:BCA:1234567890:PT SEHAT:company']);
    expect(find.byKey(const Key('payout-send')), findsNothing);
  });

  testWidgets('owner sees masked number and can remove it when closed', (
    tester,
  ) async {
    final p = FakePayouts(
      const PayoutOverview(
        businesses: [
          PayoutBusiness(
            merchantId: 'm1',
            name: 'Klinik Sehat',
            status: 'active',
            bankName: 'BCA',
            last4: '7890',
          ),
        ],
      ),
    );
    await pump(tester, p);
    expect(find.text('BCA ••••7890: aktif'), findsOneWidget);
    await tester.tap(find.byTooltip('Hapus rekening'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hapus'));
    await tester.pumpAndSettle();
    expect(p.calls, ['remove:m1']);
  });

  testWidgets('administrator activates or asks for a correction', (
    tester,
  ) async {
    final p = FakePayouts(const PayoutOverview(), const [
      AdminPayoutAccount(
        merchantId: 'm1',
        businessName: 'Klinik Sehat',
        bankName: 'BCA',
        accountNumber: '1234567890',
        holderName: 'PT SEHAT',
        holderType: 'company',
        status: 'submitted',
        submittedAt: 't1',
      ),
    ]);
    await pump(tester, p);
    expect(find.text('1 menunggu diperiksa'), findsOneWidget);
    await tester.tap(find.byKey(const Key('payout-admin-card')));
    await tester.pumpAndSettle();
    for (final (button, text) in [
      ('approve-m1', 'SBS-1'),
      ('reject-m1', 'Nama berbeda'),
    ]) {
      await tester.tap(find.byKey(ValueKey(button)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('review-text')), text);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
    }
    expect(p.calls, [
      'review:m1:t1:SBS-1:null',
      'review:m1:t1:null:Nama berbeda',
    ]);
  });
}
