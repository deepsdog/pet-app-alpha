// Kumpaw Premium (041): sales switches, buying, restoring and errors.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart' show ProductDetails;
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:kumpaw/screens/member_discount_screens.dart';
import 'package:kumpaw/screens/premium_screen.dart';
import 'package:kumpaw/services/member_discounts.dart';
import 'package:kumpaw/services/premium.dart';

import 'member_discounts_test.dart' show FakeDiscounts;

class FakePremiumBackend implements PremiumBackend {
  PremiumInfo info;
  Object? error;
  final calls = <String>[];
  FakePremiumBackend([this.info = const PremiumInfo()]);
  @override
  Future<PremiumInfo> mine() async => info;
  @override
  Future<void> verify(String provider, String reference) async {
    calls.add('verify:$provider:$reference');
    if (error != null) throw error!;
    info = PremiumInfo(
      premium: true,
      until: DateTime(2027, 12, 28, 12),
      provider: provider,
      productId: 'kumpaw_premium_yearly',
      autoRenew: true,
      salesAndroid: true,
      salesIos: true,
    );
  }

  @override
  Future<void> refresh() async => calls.add('refresh');
}

class FakeStore implements PremiumStore {
  @override
  final String provider;
  FakeStore([this.provider = 'play_store']);
  final events = StreamController<List<StorePurchase>>.broadcast();
  final calls = <String>[];
  Map<PremiumPlan, PlanPrice> answer = const {
    PremiumPlan.yearly: PlanPrice(
      'Rp 290.000',
      intro: 'Rp 230.000',
      introPeriods: 1,
    ),
    PremiumPlan.monthly: PlanPrice(
      'Rp 29.000',
      intro: 'Rp 9.000',
      introPeriods: 3,
    ),
  };
  void send(StoreEvent e, [String ref = 'tok']) =>
      events.add([StorePurchase(e, ref, () async => calls.add('finish:$ref'))]);
  @override
  Stream<List<StorePurchase>> get purchases => events.stream;
  @override
  Future<Map<PremiumPlan, PlanPrice>> prices() async => answer;
  @override
  Future<void> buy(PremiumPlan plan, String userId) async =>
      calls.add('buy:${plan.name}:$userId');
  @override
  Future<void> restore() async => calls.add('restore');
}

const open = PremiumInfo(salesAndroid: true, salesIos: true);

Future<void> pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(390 * 3, 1800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: home));
  await tester.pumpAndSettle();
}

final buyButton = find.byKey(const Key('buy-premium'));
bool canBuy(WidgetTester t) =>
    t.widget<FilledButton>(buyButton).onPressed != null;

void main() {
  testWidgets('sales off: price and support message, nothing to buy', (
    tester,
  ) async {
    final store = FakeStore();
    await pump(
      tester,
      PremiumScreen(premium: PremiumService(FakePremiumBackend(), store, 'u1')),
    );
    expect(find.text('Rp230.000 per tahun'), findsOneWidget);
    expect(find.text('Rp9.000 per bulan'), findsOneWidget);
    for (final (plan, normal) in [
      ('monthly', 'Rp29.000'),
      ('yearly', 'Rp290.000'),
    ]) {
      final crossed = tester.widget<Text>(
        find.byKey(ValueKey('crossed-$plan')),
      );
      expect(crossed.data, normal);
      expect(crossed.style!.decoration, TextDecoration.lineThrough);
    }
    expect(
      find.text(
        'Rp9.000 per bulan selama 3 bulan pertama, lalu Rp29.000 per bulan sampai Anda berhenti.',
      ),
      findsOneWidget,
    );
    expect(find.text('Gratis 2 bulan'), findsOneWidget);
    expect(
      find.descendant(
        of: buyButton,
        matching: find.byKey(const Key('premium-support')),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('plan-yearly')));
    await tester.pump();
    expect(find.text('Mulai Premium, Rp230.000 tahun pertama'), findsOneWidget);
    expect(
      find.text(
        'Rp230.000 untuk tahun pertama, lalu Rp290.000 per tahun sampai Anda berhenti.',
      ),
      findsOneWidget,
    );
    expect(canBuy(tester), isFalse);
    expect(find.text('Segera hadir'), findsOneWidget);
    expect(store.calls, isEmpty);
  });

  testWidgets('buying: the server checks first, then the store is told', (
    tester,
  ) async {
    final store = FakeStore(), backend = FakePremiumBackend(open);
    final service = PremiumService(backend, store, 'u1');
    await pump(tester, PremiumScreen(premium: service));
    expect(store.calls, ['restore'], reason: 'looks for interrupted ones');
    expect(find.byKey(const Key('premium-renewal')), findsOneWidget);
    expect(find.text('Mulai Premium, Rp 9.000 per bulan'), findsOneWidget);
    await tester.tap(buyButton);
    await tester.pump();
    expect(store.calls.last, 'buy:monthly:u1');
    expect(canBuy(tester), isFalse, reason: 'no second purchase meanwhile');
    expect(service.info.premium, isFalse);
    store.send(StoreEvent.paid);
    await tester.pumpAndSettle();
    expect(backend.calls, ['verify:play_store:tok']);
    expect(store.calls.last, 'finish:tok');
    expect(find.byKey(const Key('premium-active')), findsOneWidget);
    expect(buyButton, findsNothing);
  });

  testWidgets('no introductory price left: normal price, yearly first', (
    tester,
  ) async {
    final store = FakeStore()
      ..answer = const {
        PremiumPlan.yearly: PlanPrice('Rp 290.000'),
        PremiumPlan.monthly: PlanPrice('Rp 29.000'),
      };
    await pump(
      tester,
      PremiumScreen(
        premium: PremiumService(FakePremiumBackend(open), store, 'u1'),
      ),
    );
    expect(find.byKey(const ValueKey('crossed-monthly')), findsNothing);
    expect(find.byKey(const ValueKey('crossed-yearly')), findsNothing);
    expect(find.byKey(const Key('premium-intro')), findsNothing);
    expect(find.text('Rp 29.000 per bulan'), findsOneWidget);
    expect(find.text('Mulai Premium, Rp 290.000 per tahun'), findsOneWidget);
  });

  group('offers of the stores', () {
    PricingPhaseWrapper phase(
      int idr, {
      int cycles = 0,
      String period = 'P1M',
    }) => PricingPhaseWrapper(
      billingCycleCount: cycles,
      billingPeriod: period,
      formattedPrice: 'Rp $idr',
      priceAmountMicros: idr * 1000000,
      priceCurrencyCode: 'IDR',
      recurrenceMode: cycles > 0
          ? RecurrenceMode.finiteRecurring
          : RecurrenceMode.infiniteRecurring,
    );
    List<GooglePlayProductDetails> play(
      List<List<PricingPhaseWrapper>> offers, [
      PremiumPlan plan = PremiumPlan.monthly,
    ]) => GooglePlayProductDetails.fromProductDetails(
      ProductDetailsWrapper(
        description: '',
        name: '',
        productId: plan.productId,
        productType: ProductType.subs,
        title: '',
        subscriptionOfferDetails: [
          for (final (i, o) in offers.indexed)
            SubscriptionOfferDetailsWrapper(
              basePlanId: 'monthly',
              offerId: '$i',
              offerTags: const [],
              offerIdToken: 'offer-$i',
              pricingPhases: o,
            ),
        ],
      ),
    );

    test('Google: the introductory offer wins, a trial is ignored', () {
      final (d, price) = playPrice(
        PremiumPlan.monthly,
        play([
          [phase(29000)],
          [phase(0, cycles: 1), phase(29000)],
          [phase(9000, cycles: 3), phase(29000)],
        ]),
      )!;
      expect(d.offerToken, 'offer-2');
      expect(
        [price.normal, price.intro, price.introPeriods],
        ['Rp 29000', 'Rp 9000', 3],
      );
      final (plain, normal) = playPrice(
        PremiumPlan.monthly,
        play([
          [phase(0, cycles: 1), phase(29000)],
          [phase(29000)],
        ]),
      )!;
      expect([plain.offerToken, normal.intro], ['offer-1', null]);
      expect(
        playPrice(
          PremiumPlan.yearly,
          play([
            [phase(29000)],
          ]),
        ),
        isNull,
      );
    });

    test('Google: the first year at an introductory price', () {
      List<GooglePlayProductDetails> year(int cycles) => play([
        [phase(290000, period: 'P1Y')],
        [
          phase(230000, cycles: cycles, period: 'P1Y'),
          phase(290000, period: 'P1Y'),
        ],
      ], PremiumPlan.yearly);
      final (d, price) = playPrice(PremiumPlan.yearly, year(1))!;
      expect(
        [d.offerToken, price.normal, price.intro],
        ['offer-1', 'Rp 290000', 'Rp 230000'],
      );
      // Two years at the lower price: the page could not say so.
      expect(playPrice(PremiumPlan.yearly, year(2))!.$2.intro, isNull);
    });

    test('Apple: only while the user is eligible', () {
      const month = SK2SubscriptionPeriod(
        value: 1,
        unit: SK2SubscriptionPeriodUnit.month,
      );
      const year = SK2SubscriptionPeriod(
        value: 1,
        unit: SK2SubscriptionPeriodUnit.year,
      );
      ProductDetails product(
        SK2SubscriptionOfferPaymentMode mode, {
        SK2SubscriptionPeriod period = month,
        int count = 3,
      }) => AppStoreProduct2Details.fromSK2Product(
        SK2Product(
          id: PremiumPlan.monthly.productId,
          displayName: '',
          displayPrice: 'Rp 29.000',
          description: '',
          price: 29000,
          type: SK2ProductType.autoRenewable,
          priceLocale: SK2PriceLocale(
            currencyCode: 'IDR',
            currencySymbol: 'Rp',
          ),
          subscription: SK2SubscriptionInfo(
            subscriptionGroupID: 'g',
            subscriptionPeriod: period,
            promotionalOffers: [
              SK2SubscriptionOffer(
                price: 9000,
                type: SK2SubscriptionOfferType.introductory,
                period: period,
                periodCount: count,
                paymentMode: mode,
              ),
            ],
          ),
        ),
      );
      final d = product(SK2SubscriptionOfferPaymentMode.payAsYouGo);
      final intro = appStorePrice(PremiumPlan.monthly, d, true)!;
      expect(
        [intro.normal, intro.intro, intro.introPeriods],
        ['Rp 29.000', 'Rp9.000', 3],
      );
      expect(appStorePrice(PremiumPlan.monthly, d, false)!.intro, isNull);
      expect(
        appStorePrice(
          PremiumPlan.monthly,
          product(SK2SubscriptionOfferPaymentMode.freeTrial),
          true,
        ),
        isNull,
      );
      for (final mode in [
        SK2SubscriptionOfferPaymentMode.payAsYouGo,
        SK2SubscriptionOfferPaymentMode.payUpFront,
      ]) {
        final first = appStorePrice(
          PremiumPlan.yearly,
          product(mode, period: year, count: 1),
          true,
        )!;
        expect([first.intro, first.introPeriods], ['Rp9.000', 1]);
      }
      expect(appStorePrice(PremiumPlan.yearly, d, true), isNull);
    });
  });

  testWidgets('a purchase that could not be checked is kept for later', (
    tester,
  ) async {
    final store = FakeStore(), backend = FakePremiumBackend(open);
    backend.error = const PremiumVerifyError('store_unavailable');
    await pump(
      tester,
      PremiumScreen(premium: PremiumService(backend, store, 'u1')),
    );
    await tester.tap(buyButton);
    store.send(StoreEvent.paid);
    await tester.pumpAndSettle();
    expect(store.calls, isNot(contains('finish:tok')));
    expect(
      find.textContaining('tidak perlu membayar dua kali'),
      findsOneWidget,
    );
  });

  testWidgets('cancelled, pending, nothing to restore, other account', (
    tester,
  ) async {
    final store = FakeStore(), backend = FakePremiumBackend(open);
    final service = PremiumService(backend, store, 'u1');
    await pump(tester, PremiumScreen(premium: service));
    await tester.tap(buyButton);
    store.send(StoreEvent.canceled);
    await tester.pumpAndSettle();
    expect(service.message, '');
    expect(canBuy(tester), isTrue);
    await tester.tap(buyButton);
    store.send(StoreEvent.pending);
    await tester.pumpAndSettle();
    expect(service.message, contains('sedang diproses'));
    await tester.tap(find.byKey(const Key('restore-premium')));
    store.events.add([]);
    await tester.pumpAndSettle();
    expect(service.message, contains('Tidak ada langganan'));
    backend.error = const PremiumVerifyError('linked_elsewhere');
    await tester.tap(find.byKey(const Key('restore-premium')));
    store.send(StoreEvent.paid);
    await tester.pumpAndSettle();
    expect(service.message, contains('akun Kumpaw lain'));
  });

  testWidgets('an interrupted purchase is delivered without a message', (
    tester,
  ) async {
    final store = FakeStore(), backend = FakePremiumBackend(open);
    final service = PremiumService(backend, store, 'u1');
    await service.start();
    store.send(StoreEvent.paid);
    await tester.pump();
    expect(service.info.premium, isTrue);
    expect(service.message, '');
  });

  testWidgets('the store is asked again when the server wants it', (
    tester,
  ) async {
    final backend = FakePremiumBackend(const PremiumInfo(refresh: true));
    await PremiumService(backend, null, 'u1').start();
    expect(backend.calls, ['refresh']);
  });

  testWidgets('web: pointed to the phone app, no purchase', (tester) async {
    await pump(
      tester,
      PremiumScreen(
        premium: PremiumService(FakePremiumBackend(open), null, 'u1'),
      ),
    );
    expect(canBuy(tester), isFalse);
    expect(find.byKey(const Key('premium-in-app')), findsOneWidget);
  });

  for (final (sales, shown) in [(false, false), (true, true)]) {
    testWidgets('iPhone card with sales ${sales ? 'on' : 'off'}', (
      tester,
    ) async {
      await pump(
        tester,
        Scaffold(
          body: PremiumCard(
            discounts: FakeDiscounts(offers: const MemberOffers()),
            premium: PremiumService(
              FakePremiumBackend(PremiumInfo(salesIos: sales)),
              FakeStore('app_store'),
              'u1',
            ),
            hideWithoutPremium: true,
          ),
        ),
      );
      expect(find.text('Premium'), shown ? findsOneWidget : findsNothing);
      if (!shown) return;
      await tester.tap(find.byKey(const Key('open-premium')));
      await tester.pumpAndSettle();
      expect(canBuy(tester), isTrue);
      expect(find.textContaining('App Store'), findsOneWidget);
      expect(find.textContaining('Google'), findsNothing);
    });
  }
}
