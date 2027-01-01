import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:kumpaw/main.dart';
import 'package:kumpaw/services/demo_store.dart';

void main() {
  testWidgets('onboarding to map and profile', (tester) async {
    final store = DemoStore();
    await tester.pumpWidget(KumpawApp(store: store));
    await tester.enterText(find.byType(TextField), 'Alex');
    await tester.ensureVisible(find.text('Mulai demo'));
    await tester.pump();
    await tester.tap(find.text('Mulai demo'));
    await tester.pumpAndSettle();
    expect(find.text('Jelajahi sekitarmu'), findsOneWidget);
    await tester.tap(find.text('Profil'));
    await tester.pumpAndSettle();
    expect(find.text('Peliharaan saya'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });
}
