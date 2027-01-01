import 'package:flutter/cupertino.dart' show CupertinoPageTransition;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/theme.dart';
import 'package:kumpaw/transitions.dart';

class _Counter extends StatefulWidget {
  const _Counter();
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int n = 0;
  @override
  Widget build(BuildContext context) =>
      TextButton(onPressed: () => setState(() => n++), child: Text('n=$n'));
}

Widget app({TargetPlatform? platform, bool reduce = false}) => MaterialApp(
  theme: kumpawTheme().copyWith(platform: platform),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
    child: child!,
  ),
  home: Builder(
    builder: (context) => Scaffold(
      body: TextButton(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('baru')),
          ),
        ),
        child: const Text('buka'),
      ),
    ),
  ),
);

Widget tabs(int i, {bool reduce = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduce),
    child: PageSwitch(
      page: i,
      child: IndexedStack(index: i, children: const [_Counter(), Text('dua')]),
    ),
  ),
);

void main() {
  // Phone size; wide screens are covered by wide_layout_test.dart.
  setUp(() {
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .implicitView!;
    view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 800);
    addTearDown(view.reset);
  });

  testWidgets('a pushed page glides in from the right and back out', (t) async {
    await t.pumpWidget(app(platform: TargetPlatform.android));
    await t.tap(find.text('buka'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    final early = t.getTopLeft(find.text('baru')).dx;
    await t.pump(const Duration(milliseconds: 100));
    final later = t.getTopLeft(find.text('baru')).dx;
    expect(early, greaterThan(later));
    expect(later, greaterThan(0));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text('baru')).dx, 0);

    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(t.getTopLeft(find.text('baru')).dx, greaterThan(0));
    await t.pumpAndSettle();
    expect(find.text('baru'), findsNothing);
  });

  testWidgets('iPhone keeps the native slide', (t) async {
    await t.pumpWidget(app(platform: TargetPlatform.iOS));
    await t.tap(find.text('buka'));
    await t.pumpAndSettle();
    expect(find.byType(CupertinoPageTransition), findsWidgets);
    await t.dragFrom(const Offset(5, 300), const Offset(330, 0));
    await t.pumpAndSettle();
    expect(find.text('baru'), findsNothing);
  });

  testWidgets('reduce motion shows the page at once', (t) async {
    await t.pumpWidget(app(platform: TargetPlatform.android, reduce: true));
    await t.tap(find.text('buka'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1));
    expect(t.getTopLeft(find.text('baru')).dx, 0);
    await t.pumpAndSettle();
  });

  testWidgets('tabs slide in the direction of the move and keep state', (
    t,
  ) async {
    await t.pumpWidget(tabs(0));
    expect(t.hasRunningAnimations, isFalse);
    await t.tap(find.text('n=0'));
    await t.pumpAndSettle();

    await t.pumpWidget(tabs(1));
    await t.pump(const Duration(milliseconds: 50));
    expect(t.getTopLeft(find.byType(IndexedStack)).dx, greaterThan(0));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.byType(IndexedStack)).dx, 0);

    await t.pumpWidget(tabs(0));
    await t.pump(const Duration(milliseconds: 50));
    expect(t.getTopLeft(find.byType(IndexedStack)).dx, lessThan(0));
    await t.pumpAndSettle();
    expect(find.text('n=1'), findsOneWidget);
  });

  testWidgets('reduce motion switches tabs at once', (t) async {
    await t.pumpWidget(tabs(0, reduce: true));
    await t.pumpWidget(tabs(1, reduce: true));
    expect(t.getTopLeft(find.byType(IndexedStack)).dx, 0);
    expect(t.hasRunningAnimations, isFalse);
  });
}
