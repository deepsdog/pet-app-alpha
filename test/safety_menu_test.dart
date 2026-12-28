// Report, unfriend and block from a chat.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/social_screens.dart';

import 'connected_test.dart' show FakeBackend;

class _Recording extends FakeBackend {
  final calls = <String>[];
  @override
  Future<void> report(String ownerId, String reason) async =>
      calls.add('report $ownerId $reason');
  @override
  Future<void> block(String ownerId) async => calls.add('block $ownerId');
  @override
  Future<void> removeConnection(String ownerId) async =>
      calls.add('unfriend $ownerId');
}

void main() {
  testWidgets('chat menu reports, unfriends and blocks', (t) async {
    final api = _Recording();
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => Navigator.of(c).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    ChatScreen(backend: api, otherId: 'x', otherName: 'Rudi'),
              ),
            ),
            child: const Text('buka'),
          ),
        ),
      ),
    );
    Future<void> choose(String item) async {
      if (find.byType(ChatScreen).evaluate().isEmpty) {
        await t.tap(find.text('buka'));
        await t.pumpAndSettle();
      }
      await t.tap(find.byKey(const ValueKey('safety-menu')));
      await t.pumpAndSettle();
      await t.tap(find.text(item));
      await t.pumpAndSettle();
    }

    await choose('Laporkan');
    await t.tap(find.text('Kirim')); // no reason yet: stays open
    await t.pumpAndSettle();
    expect(find.text('Laporkan Rudi?'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'Kasar');
    await t.pump();
    await t.tap(find.text('Kirim'));
    await t.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);

    await choose('Blokir');
    await t.tap(find.text('Batal'));
    await t.pumpAndSettle();
    expect(api.calls, ['report x Kasar']);

    await choose('Hapus teman');
    await t.tap(find.widgetWithText(FilledButton, 'Hapus teman'));
    await t.pumpAndSettle();
    expect(find.byType(ChatScreen), findsNothing);

    await choose('Blokir');
    await t.tap(find.widgetWithText(FilledButton, 'Blokir'));
    await t.pumpAndSettle();
    expect(find.byType(ChatScreen), findsNothing);
    expect(api.calls, ['report x Kasar', 'unfriend x', 'block x']);
  });
}
