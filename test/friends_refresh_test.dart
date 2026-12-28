// The friends tab reloads by itself: when opened, while on screen, and when
// the app returns from the background.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/social_screens.dart';
import 'package:kumpaw/services/social.dart';

import 'connected_test.dart' show FakeBackend, fakePicker;

class _Counting extends FakeBackend {
  int loads = 0;
  @override
  Future<List<Connection>> connections() {
    loads++;
    return super.connections();
  }
}

void main() {
  testWidgets('friends tab reloads by itself', (t) async {
    final api = _Counting();
    Future<void> show(bool active) => t.pumpWidget(
      MaterialApp(
        home: FriendsTab(backend: api, picker: fakePicker, active: active),
      ),
    );
    await show(false);
    await t.pumpAndSettle();
    expect(api.loads, 1);
    await t.pump(const Duration(seconds: 21));
    expect(api.loads, 1, reason: 'hidden tab does not poll');
    await show(true);
    await t.pump();
    expect(api.loads, 2, reason: 'opened');
    await t.pump(const Duration(seconds: 21));
    expect(api.loads, 3, reason: 'on screen');
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await t.pump(const Duration(seconds: 41));
    expect(api.loads, 3, reason: 'no polling in the background');
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await t.pump();
    expect(api.loads, 4, reason: 'back in the app');
  });
}
