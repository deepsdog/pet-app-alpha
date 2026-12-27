import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/member_discount_screens.dart';
import 'package:kumpaw/screens/services_screens.dart';
import 'package:kumpaw/services/commerce.dart';
import 'package:kumpaw/services/member_discounts.dart';

import 'connected_test.dart' show FakeBackend, fakeGps;

class FakeDiscounts implements MemberDiscountBackend {
  MemberOffers offers;
  List<BusinessOffers> businesses;
  List<MemberOffer>? admin;
  CodeCheck answer;
  final calls = <String>[];
  FakeDiscounts({
    this.offers = const MemberOffers(),
    this.businesses = const [],
    this.admin,
    this.answer = const CodeCheck('unknown'),
  });
  @override
  Future<MemberOffers> forMe() async => offers;
  @override
  Future<MemberCode> code(String id) async {
    calls.add('code:$id');
    return MemberCode('123456', DateTime(2026, 12, 27, 14, 5));
  }

  @override
  Future<List<BusinessOffers>> mine() async => businesses;
  @override
  Future<void> create(String m, NewMemberOffer o) async => calls.add(
    'create:$m:${o.kind}:${o.value}:${o.appliesTo}:${o.minSpendIdr}:${o.usage}:${o.months}',
  );
  @override
  Future<void> stop(String id) async => calls.add('stop:$id');
  @override
  Future<CodeCheck> redeem(String m, String code) async {
    calls.add('redeem:$m:$code');
    return answer;
  }

  @override
  Future<List<MemberOffer>?> adminOffers() async => admin;
  @override
  Future<void> adminStop(String id, String note) async =>
      calls.add('adminStop:$id:$note');
}

MemberOffer grooming({bool used = false, String usage = 'monthly'}) =>
    MemberOffer(
      id: 'o1',
      kind: 'percent',
      value: 15,
      appliesTo: 'Semua paket grooming',
      usage: usage,
      endsAt: DateTime(2027, 3, 27, 12),
      minSpendIdr: 100000,
      merchantName: 'Salon Contoh',
      city: 'Jakarta Selatan',
      distanceKm: 1.2,
      used: used,
      usedCount: 4,
    );

Future<void> pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(390 * 3, 3200 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: home));
  await tester.pumpAndSettle();
}

ServicesTab tab(FakeDiscounts d, {bool ios = false, bool owner = false}) =>
    ServicesTab(
      backend: FakeBackend()
        ..memberDiscounts = d
        ..ownMerchants = [
          if (owner) const OwnMerchant('m1', 'Salon Contoh', 'verified'),
        ],
      locator: fakeGps,
      iosVariant: ios,
    );

void main() {
  testWidgets('without Premium: only the number of discounts, no price', (
    tester,
  ) async {
    await pump(
      tester,
      tab(FakeDiscounts(offers: const MemberOffers(count: 4))),
    );
    expect(
      find.text('4 diskon dari usaha mitra sudah disiapkan.'),
      findsOneWidget,
    );
    expect(find.text('Segera hadir'), findsOneWidget);
    expect(find.byKey(const Key('member-discounts')), findsNothing);
    expect(find.textContaining('Rp'), findsNothing);
  });

  testWidgets('iOS shows nothing about Premium or the partnership', (
    tester,
  ) async {
    await pump(
      tester,
      tab(
        FakeDiscounts(
          offers: const MemberOffers(count: 4),
          businesses: const [BusinessOffers('m1', 'Salon Contoh')],
        ),
        ios: true,
        owner: true,
      ),
    );
    expect(find.textContaining('Premium'), findsNothing);
    expect(find.textContaining('diskon'), findsNothing);
  });

  testWidgets('a Premium user makes a code at the till', (tester) async {
    final d = FakeDiscounts(
      offers: MemberOffers(premium: true, count: 1, offers: [grooming()]),
    );
    await pump(tester, tab(d));
    await tester.tap(find.byKey(const Key('member-discounts')));
    await tester.pumpAndSettle();
    expect(find.text('Diskon 15%'), findsOneWidget);
    expect(find.text('Minimal belanja Rp100.000'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('use-offer-o1')));
    await tester.pumpAndSettle();
    expect(d.calls, isEmpty, reason: 'asks first');
    await tester.tap(find.byKey(const Key('make-code')));
    await tester.pumpAndSettle();
    expect(d.calls, ['code:o1']);
    expect(find.text('123 456'), findsOneWidget);
  });

  testWidgets('a used discount cannot be used again', (tester) async {
    await pump(
      tester,
      MemberOffersScreen(
        discounts: FakeDiscounts(
          offers: MemberOffers(premium: true, offers: [grooming(used: true)]),
        ),
      ),
    );
    expect(find.text('Sudah dipakai bulan ini'), findsOneWidget);
    final b = tester.widget<FilledButton>(
      find.byKey(const ValueKey('use-offer-o1')),
    );
    expect(b.onPressed, isNull);
  });

  testWidgets('a business offers a discount only after accepting the terms', (
    tester,
  ) async {
    final d = FakeDiscounts(
      businesses: const [BusinessOffers('m1', 'Salon Contoh')],
    );
    await pump(tester, tab(d, owner: true));
    await tester.tap(find.byKey(const ValueKey('member-discount-m1')));
    await tester.pumpAndSettle();
    Future<void> send() async {
      await tester.tap(find.byKey(const Key('offer-send')));
      await tester.pumpAndSettle();
    }

    await tester.enterText(find.byKey(const Key('offer-value')), '3');
    await send();
    expect(find.text('Diskon harus antara 5 dan 100 persen.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('offer-value')), '20');
    await send();
    expect(find.text('Isi diskon ini berlaku untuk apa.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('offer-applies')), 'Mandi');
    await tester.enterText(find.byKey(const Key('offer-min')), '50.000');
    await tester.tap(find.byKey(const ValueKey('offer-usage-once')));
    await tester.tap(find.byKey(const ValueKey('offer-months-6')));
    await send();
    expect(
      find.text('Centang persetujuan ketentuan kerja sama dahulu.'),
      findsOneWidget,
    );
    expect(d.calls, isEmpty);
    await tester.tap(find.byKey(const Key('offer-agree')));
    await tester.pumpAndSettle();
    await send();
    expect(d.calls, ['create:m1:percent:20:Mandi:50000:once:6']);
    expect(
      find.text('Diskon ditayangkan untuk anggota Premium.'),
      findsOneWidget,
    );
  });

  testWidgets('a business checks codes and stops a discount', (tester) async {
    final d = FakeDiscounts(
      businesses: [
        BusinessOffers('m1', 'Salon Contoh', [grooming()]),
      ],
      answer: CodeCheck('ok', offer: grooming()),
    );
    await pump(
      tester,
      MerchantDiscountScreen(
        discounts: d,
        merchantId: 'm1',
        businessName: 'Salon Contoh',
      ),
    );
    Future<void> check(String code) async {
      await tester.enterText(find.byKey(const Key('check-code')), code);
      await tester.tap(find.byKey(const Key('check-code-button')));
      await tester.pumpAndSettle();
    }

    await check('123');
    expect(find.text('Kode terdiri dari 6 angka.'), findsOneWidget);
    await check('123 456');
    expect(d.calls, ['redeem:m1:123456']);
    expect(find.text('Kode sah. Berikan Diskon 15%'), findsOneWidget);
    d.answer = const CodeCheck('expired');
    await check('123456');
    expect(find.byKey(const ValueKey('code-expired')), findsOneWidget);
    expect(find.textContaining('Dipakai 4 kali'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('stop-offer-o1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('stop-offer-yes')));
    await tester.pumpAndSettle();
    expect(d.calls.last, 'stop:o1');
  });

  testWidgets('an administrator stops a discount with a reason', (
    tester,
  ) async {
    final d = FakeDiscounts(admin: [grooming()]);
    await pump(tester, tab(d));
    await tester.tap(find.byKey(const Key('admin-discount-card')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admin-stop-o1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('admin-stop-yes')));
    await tester.pumpAndSettle();
    expect(find.text('Isi alasannya.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('admin-stop-note')), 'Keluhan');
    await tester.tap(find.byKey(const Key('admin-stop-yes')));
    await tester.pumpAndSettle();
    expect(d.calls, ['adminStop:o1:Keluhan']);
  });

  test('a fixed amount needs a minimum spend that is not smaller', () {
    String? v(int value, int? min) => NewMemberOffer(
      kind: 'amount',
      value: value,
      appliesTo: 'Vitamin',
      usage: 'once',
      months: 1,
      minSpendIdr: min,
    ).validate();
    expect(v(25000, null), isNull);
    expect(v(25000, 100000), isNull);
    expect(v(25000, 20000), isNotNull);
    expect(v(500, null), isNotNull);
  });
}
