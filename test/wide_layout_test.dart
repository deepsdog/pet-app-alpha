import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/connected.dart';
import 'package:kumpaw/theme.dart';
import 'package:kumpaw/wide_layout.dart';

import 'connected_test.dart' show FakeBackend, fakeGps, fakePicker;

void screen(WidgetTester t, Size size) {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Widget home() => MaterialApp(
  theme: kumpawTheme(),
  home: ConnectedHome(
    backend: FakeBackend(),
    locator: fakeGps,
    picker: fakePicker,
    mapsEnabled: false,
  ),
);

Widget pushed(TargetPlatform platform) => MaterialApp(
  theme: kumpawTheme().copyWith(platform: platform),
  home: Builder(
    builder: (context) => TextButton(
      onPressed: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: ListView(
              children: [
                for (var i = 0; i < 80; i++)
                  SizedBox(height: 50, child: Text('baris $i')),
              ],
            ),
          ),
        ),
      ),
      child: const Text('buka'),
    ),
  ),
);

double offset(WidgetTester t) =>
    t.state<ScrollableState>(find.byType(Scrollable)).position.pixels;

void main() {
  testWidgets('phone: menu below, full width', (t) async {
    screen(t, const Size(390, 844));
    await t.pumpWidget(home());
    await t.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(t.getSize(find.byType(IndexedStack).first).width, 390);
  });

  testWidgets('tablet and laptop: menu on the left, column in the middle', (
    t,
  ) async {
    for (final (size, width) in const [
      (Size(1200, 800), 480.0),
      (Size(800, 1200), 480.0),
      (Size(1366, 620), 400.0),
    ]) {
      screen(t, size);
      await t.pumpWidget(home());
      await t.pumpAndSettle();
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      final page = t.getRect(find.byType(IndexedStack).first);
      expect(page.width, width);
      final rail = t.getRect(find.byType(NavigationRail)).right;
      expect(page.center.dx, closeTo((rail + size.width) / 2, 1));
    }
  });

  testWidgets('tabs stay above the system bar without a menu below', (t) async {
    screen(t, const Size(1200, 800));
    t.view.padding = const FakeViewPadding(bottom: 48);
    await t.pumpWidget(home());
    await t.pumpAndSettle();
    expect(t.getRect(find.byType(IndexedStack).first).bottom, 752);
  });

  testWidgets('turning the tablet keeps the tab and what was typed', (t) async {
    screen(t, const Size(600, 960));
    await t.pumpWidget(home());
    await t.pumpAndSettle();
    await t.tap(find.text('Komunitas').last);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'kucing');
    t.view.physicalSize = const Size(960, 600);
    await t.pumpAndSettle();
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.text('kucing'), findsOneWidget);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('pushed page is a column; its sides scroll it: $platform', (
      t,
    ) async {
      screen(t, const Size(1200, 800));
      await t.pumpWidget(pushed(platform));
      await t.tap(find.text('buka'));
      await t.pumpAndSettle();
      expect(t.getRect(find.byType(ListView)).width, maxPageWidth);

      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      mouse.hover(const Offset(60, 400));
      await t.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
      await t.pumpAndSettle();
      expect(offset(t), 120);

      await t.dragFrom(const Offset(1150, 600), const Offset(0, -200));
      await t.pumpAndSettle();
      expect(offset(t), greaterThan(250));
    });
  }
}
