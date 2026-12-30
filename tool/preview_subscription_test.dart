// Previews of the merchant plan screens (034).
// Run: flutter test tool/preview_subscription_test.dart --update-goldens
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/subscription_screens.dart';
import 'package:kumpaw/services/subscription.dart';
import 'package:kumpaw/theme.dart';

import '../test/subscription_test.dart' show FakeSubscriptions, account;
import 'preview_test.dart' show loadFont, shoot;

void main() {
  setUpAll(() async {
    await loadFont('Nunito', [
      for (final w in [400, 600, 700, 800]) 'assets/fonts/Nunito-$w.ttf',
    ]);
    await loadFont('Fredoka', [
      for (final w in [500, 600, 700]) 'assets/fonts/Fredoka-$w.ttf',
    ]);
    await loadFont('MaterialIcons', [
      '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter'}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]);
  });
  Widget app(Widget home) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: kumpawTheme(),
    home: home,
  );
  final until = DateTime(2027, 3, 26, 12);
  BusinessPlan plan(String p, {ProBill? bill}) => BusinessPlan(
    merchantId: 'm1',
    name: 'Klinik Contoh',
    plan: p,
    until: until,
    bill: bill,
    phone: '0812',
  );

  testWidgets('plan', (tester) async {
    await shoot(
      tester,
      app(
        ProPlanScreen(
          subscriptions: FakeSubscriptions(
            PlanOverview(account: account, businesses: [plan('trial')]),
          ),
          merchantId: 'm1',
        ),
      ),
      '42_langganan_paket',
    );
  });
  testWidgets('bill', (tester) async {
    await shoot(
      tester,
      app(
        ProPlanScreen(
          subscriptions: FakeSubscriptions(
            PlanOverview(
              account: account,
              online: true,
              businesses: [
                plan(
                  'trial',
                  bill: const ProBill(
                    id: 'b1',
                    reference: 'KMP12AB34C',
                    months: 3,
                    amountIdr: 597000,
                  ),
                ),
              ],
            ),
          ),
          merchantId: 'm1',
        ),
      ),
      '43_langganan_tagihan',
    );
  });
  testWidgets('administrator', (tester) async {
    await shoot(
      tester,
      app(
        AdminProScreen(
          subscriptions: FakeSubscriptions(
            const PlanOverview(),
            admin: AdminProOverview(
              account: account,
              payments: [
                AdminProPayment(
                  id: 'b1',
                  businessName: 'Klinik Contoh',
                  reference: 'KMP12AB34C',
                  status: 'reported',
                  months: 3,
                  amountIdr: 597000,
                  senderName: 'Ani',
                  createdAt: until,
                ),
              ],
              businesses: [plan('trial')],
            ),
          ),
        ),
      ),
      '44_langganan_konfirmasi',
    );
  });
}
