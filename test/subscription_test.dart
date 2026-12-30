import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/merchant_listing_screens.dart';
import 'package:kumpaw/screens/services_screens.dart';
import 'package:kumpaw/screens/subscription_screens.dart';
import 'package:kumpaw/services/commerce.dart';
import 'package:kumpaw/services/subscription.dart';

import 'connected_test.dart' show FakeBackend, fakeGps;

class FakeSubscriptions implements SubscriptionBackend {
  PlanOverview overview;
  AdminProOverview? admin;
  List<OwnPromo> running;
  final calls = <String>[];
  FakeSubscriptions(this.overview, {this.admin, this.running = const []});
  @override
  Future<PlanOverview> mine() async => overview;
  @override
  Future<void> createBill(String m, int months) async {
    calls.add('bill:$m:$months');
    overview = PlanOverview(
      account: overview.account,
      online: overview.online,
      businesses: [
        BusinessPlan(
          merchantId: m,
          name: 'Klinik Contoh',
          plan: 'basic',
          bill: ProBill(
            id: 'b1',
            reference: 'KMP12AB34C',
            months: months,
            amountIdr: overview.priceIdr * months,
          ),
        ),
      ],
    );
  }

  @override
  Future<void> reportTransfer(String id, String sender) async =>
      calls.add('report:$id:$sender');
  @override
  Future<void> cancelBill(String id) async => calls.add('cancel:$id');
  bool paid = false;
  @override
  Future<Uri> payOnline(String? id) async {
    calls.add('pay:$id');
    return Uri.parse('https://sandbox.doku.com/c/1');
  }

  @override
  Future<bool> checkOnline(String? id) async {
    calls.add('check:$id');
    return paid;
  }

  @override
  Future<List<OwnPromo>> promos(String m) async => running;
  @override
  Future<void> createPromo(
    String m, {
    required String title,
    required String body,
    required double radiusKm,
    required int days,
  }) async => calls.add('promo:$m:$title:$radiusKm:$days');
  @override
  Future<void> endPromo(String id) async => calls.add('end:$id');
  @override
  Future<AdminProOverview?> adminOverview() async => admin;
  @override
  Future<void> adminSetAccount(BankAccount a) async =>
      calls.add('account:${a.bankName}:${a.accountNumber}:${a.holderName}');
  @override
  Future<void> adminReview(String id, bool received, {String? note}) async =>
      calls.add('review:$id:$received');
}

const account = BankAccount('BCA', '1234567890', 'PT CONTOH');
final later = DateTime(2027, 3, 26, 12);
BusinessPlan clinic(String plan, {ProBill? bill}) => BusinessPlan(
  merchantId: 'm1',
  name: 'Klinik Contoh',
  plan: plan,
  until: later,
  bill: bill,
  phone: '0812-0000-1111',
);

Future<void> pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(390 * 3, 3200 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: home));
  await tester.pumpAndSettle();
}

FakeBackend backendWith(FakeSubscriptions s) => FakeBackend()
  ..subscriptions = s
  ..ownMerchants = [const OwnMerchant('m1', 'Klinik Contoh', 'verified')];

void main() {
  testWidgets('web: choose months, make the bill, report the transfer', (
    tester,
  ) async {
    final s = FakeSubscriptions(
      PlanOverview(account: account, businesses: [clinic('basic')]),
    );
    await pump(
      tester,
      ServicesTab(backend: backendWith(s), locator: fakeGps, sellPlans: true),
    );
    expect(find.text('Paket Dasar'), findsOneWidget);
    expect(find.text('Kelola promo'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('plan-m1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('months-3')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Total Rp597.000'), findsOneWidget);
    await tester.tap(find.byKey(const Key('plan-order')));
    await tester.pumpAndSettle();
    expect(s.calls, ['bill:m1:3']);
    expect(find.text('1234567890'), findsOneWidget);
    expect(find.text('KMP12AB34C'), findsOneWidget);
    await tester.tap(find.byKey(const Key('bill-report')));
    await tester.pumpAndSettle();
    expect(find.text('Isi nama pengirim transfer.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('bill-sender')), 'Ani');
    await tester.tap(find.byKey(const Key('bill-report')));
    await tester.pumpAndSettle();
    expect(s.calls.last, 'report:b1:Ani');
  });

  testWidgets('no bill can be made before Kumpaw entered its account', (
    tester,
  ) async {
    await pump(
      tester,
      ProPlanScreen(
        subscriptions: FakeSubscriptions(
          PlanOverview(businesses: [clinic('trial')]),
        ),
        merchantId: 'm1',
      ),
    );
    expect(find.byKey(const Key('plan-closed')), findsOneWidget);
    expect(find.byKey(const Key('plan-order')), findsNothing);
    expect(find.text('Pro, masa gratis sampai 26/03/2027'), findsOneWidget);
  });

  testWidgets('web: pay the bill online, without a bank account', (
    tester,
  ) async {
    final opened = <Uri>[];
    final s = FakeSubscriptions(
      PlanOverview(online: true, businesses: [clinic('basic')]),
    );
    Widget screen(Key k) => ProPlanScreen(
      key: k,
      subscriptions: s,
      merchantId: 'm1',
      openPage: (u) async {
        opened.add(u);
        return true;
      },
    );
    await pump(tester, screen(const Key('a')));
    await tester.tap(find.byKey(const Key('plan-order')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('bill-report')), findsNothing);
    expect(find.byKey(const Key('bill-check')), findsNothing);
    expect(find.textContaining(sellerName), findsOneWidget);
    await tester.tap(find.byKey(const Key('bill-online')));
    await tester.pumpAndSettle();
    expect(opened.single.host, 'sandbox.doku.com');
    expect(s.calls, ['bill:m1:1', 'pay:b1']);

    // Back from DOKU: asked once by itself, then on request.
    const bill = ProBill(
      id: 'b1',
      reference: 'KMP12AB34C',
      months: 1,
      amountIdr: 199000,
      onlinePending: true,
    );
    s.overview = PlanOverview(
      online: true,
      account: account,
      businesses: [clinic('basic', bill: bill)],
    );
    s.calls.clear();
    await pump(tester, screen(const Key('b')));
    expect(s.calls, ['check:b1']);
    expect(find.byKey(const Key('plan-status')), findsNothing);
    expect(find.text('Atau transfer bank'), findsOneWidget);
    s.paid = true;
    await tester.tap(find.byKey(const Key('bill-check')));
    await tester.pumpAndSettle();
    expect(find.text('Pembayaran diterima. Pro sudah aktif.'), findsOneWidget);
  });

  testWidgets('admin tests DOKU and sees payments that need a check', (
    tester,
  ) async {
    final opened = <Uri>[];
    final s = FakeSubscriptions(
      const PlanOverview(),
      admin: const AdminProOverview(
        onlineMode: 1,
        lastTest: 'pending',
        onlineReview: [
          OnlineReview(
            invoice: 'KMP1D2',
            amountIdr: 199000,
            businessName: 'Klinik Contoh',
            note: 'Tagihan sudah lunas sebelumnya',
          ),
        ],
      ),
    );
    await pump(
      tester,
      AdminProScreen(
        subscriptions: s,
        openPage: (u) async {
          opened.add(u);
          return true;
        },
      ),
    );
    expect(find.textContaining('kode KMP1D2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('online-test')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('online-check')));
    await tester.pumpAndSettle();
    expect(opened.length, 1);
    expect(s.calls, ['pay:null', 'check:null']);
    expect(find.text('Pembayaran uji belum tercatat di DOKU.'), findsOneWidget);
    s.admin = const AdminProOverview();
    await pump(tester, AdminProScreen(key: const Key('off'), subscriptions: s));
    expect(find.byKey(const Key('online-test')), findsNothing);
  });

  // App Store 3.1.1/3.1.3 and Google Play Payments policy.
  for (final ios in [true, false]) {
    testWidgets('${ios ? 'iOS' : 'Android'} app never mentions buying', (
      tester,
    ) async {
      for (final plan in ['basic', 'trial', 'pro']) {
        await pump(
          tester,
          ServicesTab(
            key: ValueKey(plan),
            backend: backendWith(
              FakeSubscriptions(
                PlanOverview(
                  account: account,
                  online: true,
                  businesses: [clinic(plan)],
                ),
              ),
            ),
            locator: fakeGps,
            iosVariant: ios,
            sellPlans: false,
          ),
        );
        expect(find.byKey(const ValueKey('plan-m1')), findsNothing);
        expect(find.textContaining('Paket'), findsNothing);
        expect(find.textContaining('Rp'), findsNothing);
        expect(
          find.byKey(const ValueKey('promos-m1')),
          !ios && plan != 'basic' ? findsOneWidget : findsNothing,
        );
      }
    });
  }

  testWidgets('admin enters the account and confirms a transfer', (
    tester,
  ) async {
    final s = FakeSubscriptions(
      const PlanOverview(),
      admin: AdminProOverview(
        payments: [
          AdminProPayment(
            id: 'b1',
            businessName: 'Klinik Contoh',
            reference: 'KMP12AB34C',
            status: 'reported',
            months: 3,
            amountIdr: 597000,
            senderName: 'Ani',
            createdAt: later,
          ),
        ],
        businesses: [clinic('basic')],
      ),
    );
    await pump(tester, Scaffold(body: AdminProCard(subscriptions: s)));
    await tester.tap(find.byKey(const Key('admin-pro-card')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('edit-account')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('account-bank')), 'BCA');
    await tester.enterText(find.byKey(const Key('account-number')), '12');
    await tester.enterText(find.byKey(const Key('account-holder')), 'PT X');
    await tester.tap(find.byKey(const Key('account-save')));
    await tester.pumpAndSettle();
    expect(find.text('Nomor rekening harus 6-20 angka.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('account-number')), '1234567');
    await tester.tap(find.byKey(const Key('account-save')));
    await tester.pumpAndSettle();
    expect(s.calls, ['account:BCA:1234567:PT X']);
    await tester.tap(find.byKey(const ValueKey('received-b1')));
    await tester.pumpAndSettle();
    expect(s.calls.length, 1, reason: 'asks first');
    await tester.tap(find.byKey(const Key('review-yes')));
    await tester.pumpAndSettle();
    expect(s.calls.last, 'review:b1:true');
  });

  testWidgets('admin card is hidden for everyone else', (tester) async {
    await pump(
      tester,
      Scaffold(
        body: AdminProCard(
          subscriptions: FakeSubscriptions(const PlanOverview()),
        ),
      ),
    );
    expect(find.byKey(const Key('admin-pro-card')), findsNothing);
  });

  testWidgets('promo is published and stopped', (tester) async {
    final s = FakeSubscriptions(
      const PlanOverview(),
      running: [OwnPromo(id: 'p1', title: 'Lama', radiusKm: 3, endsAt: later)],
    );
    await pump(
      tester,
      PromoScreen(subscriptions: s, merchantId: 'm1', businessName: 'Klinik'),
    );
    await tester.tap(find.byKey(const Key('promo-send')));
    await tester.pumpAndSettle();
    expect(s.calls, isEmpty);
    await tester.enterText(find.byKey(const Key('promo-title')), 'Diskon');
    await tester.tap(find.byKey(const Key('promo-send')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('end-promo-p1')));
    await tester.pumpAndSettle();
    expect(s.calls, ['promo:m1:Diskon:3.0:7', 'end:p1']);
  });

  testWidgets('booking button only for businesses on Pro', (tester) async {
    for (final pro in [false, true]) {
      await pump(
        tester,
        Scaffold(
          key: ValueKey(pro),
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => showMerchantSheet(
                c,
                Merchant(
                  id: 'm1',
                  name: 'Klinik',
                  category: 'vet',
                  isFeatured: pro,
                ),
                backend: FakeBackend(),
              ),
              child: const Text('buka'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('buka'));
      await tester.pumpAndSettle();
      final book = find.byKey(const Key('merchant-book'));
      expect(book, pro ? findsOneWidget : findsNothing);
      if (pro) {
        await tester.tap(book);
        await tester.pumpAndSettle();
        expect(find.text('Kirim permintaan'), findsOneWidget);
      } else {
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
      }
    }
  });
}
