// Kumpaw Premium (041): sales switches, buying, restoring and errors.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
  Map<PremiumPlan, String> answer = {
    PremiumPlan.yearly: 'Rp 290.000',
    PremiumPlan.monthly: 'Rp 29.000',
  };
  void send(StoreEvent e, [String ref = 'tok']) =>
      events.add([StorePurchase(e, ref, () async => calls.add('finish:$ref'))]);
  @override
  Stream<List<StorePurchase>> get purchases => events.stream;
  @override
  Future<Map<PremiumPlan, String>> prices() async => answer;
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
    expect(find.text('Rp290.000 per tahun'), findsOneWidget);
    expect(find.text('Rp29.000 per bulan'), findsOneWidget);
    expect(find.text('Gratis 2 bulan'), findsOneWidget);
    expect(
      find.descendant(
        of: buyButton,
        matching: find.byKey(const Key('premium-support')),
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
    await tester.tap(find.byKey(const ValueKey('plan-monthly')));
    await tester.pump();
    expect(find.text('Mulai Premium, Rp 29.000 per bulan'), findsOneWidget);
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
