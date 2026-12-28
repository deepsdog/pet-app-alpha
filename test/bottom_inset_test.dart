// Buttons must stay above the phone's system navigation bar (Pak D
// 2026-12-28: Terbitkan sat under the three Android buttons).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/pet_posts_screens.dart';
import 'package:kumpaw/services/backend.dart';
import 'package:kumpaw/services/pet_posts.dart';

class _Api extends Fake implements Backend {
  @override
  Future<List<Map<String, dynamic>>> myPets() async => [
    {'id': 'pet1', 'name': 'Jack', 'species': 'Dog'},
  ];
}

class _Posts extends Fake implements PostsBackend {}

void main() {
  testWidgets('Terbitkan sits above the system navigation bar', (tester) async {
    const bar = 48.0;
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 600)
      ..padding = const FakeViewPadding(top: 24, bottom: bar)
      ..viewPadding = const FakeViewPadding(top: 24, bottom: bar);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: CreatePostScreen(
          backend: _Api(),
          posts: _Posts(),
          photoPicker: () async => null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final publish = find.byKey(const ValueKey('publish-post'));
    await tester.scrollUntilVisible(
      publish,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.getRect(publish).bottom, lessThanOrEqualTo(600 - bar));
  });

  test('every page keeps its content above the navigation bar', () {
    // These handle the bottom edge themselves: the map draws edge to edge
    // with a SafeArea panel, the others sit above their own bottom bar.
    const own = {
      'live_location_screens.dart: Column',
      'feed_preferences_screen.dart: ListView',
      'connected.dart: PageSwitch',
      'pet_posts_screens.dart: ValueListenableBuilder',
    };
    final missing = <String>[];
    for (final f in Directory('lib/screens').listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      for (final m in RegExp(
        r'^ +body: ([A-Z]\w*|needed)',
        multiLine: true,
      ).allMatches(f.readAsStringSync())) {
        final entry = '$name: ${m[1]}';
        if (m[1] != 'SafeArea' && !own.contains(entry)) missing.add(entry);
      }
    }
    expect(missing, isEmpty, reason: 'Wrap body in SafeArea(top: false)');
  });
}
