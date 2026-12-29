import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import 'wide_layout.dart';

/// Page transitions for the whole app (Pak D 2026-12-27). Pushed pages get
/// theirs from the theme ([kumpawPageTransitions]), so new screens that use
/// MaterialPageRoute need no extra code. Pages swapped in place (bottom tabs,
/// login to home) use [PageSwitch].
///
/// iPhone and Mac keep the native slide: it carries the swipe-back gesture.
const kumpawPageTransitions = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: KumpawPageTransitionsBuilder(),
    TargetPlatform.windows: KumpawPageTransitionsBuilder(),
    TargetPlatform.linux: KumpawPageTransitionsBuilder(),
    TargetPlatform.fuchsia: KumpawPageTransitionsBuilder(),
    TargetPlatform.iOS: _NativeSlideBuilder(),
    TargetPlatform.macOS: _NativeSlideBuilder(),
  },
);

/// Middle column on tablets and web. The first page (login, home) sets its own
/// width, because home has the menu beside the column.
Widget _column(PageRoute<Object?> route, BuildContext context, Widget child) =>
    route.isFirst
    ? child
    : WidePage(sides: sidesOf(context, route.settings), child: child);

class _NativeSlideBuilder extends CupertinoPageTransitionsBuilder {
  const _NativeSlideBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => super.buildTransitions(
    route,
    context,
    animation,
    secondaryAnimation,
    _column(route, context, child),
  );
}

/// The new page glides in from the right as a rounded card while the page
/// below it moves back a little. Closing a page plays it in reverse.
class KumpawPageTransitionsBuilder extends PageTransitionsBuilder {
  const KumpawPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 380);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 280);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    child = _column(route, context, child);
    // "Reduce motion" in the phone settings.
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final enter = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    final cover = secondaryAnimation.drive(
      CurveTween(curve: Curves.easeOutCubic),
    );
    final backdrop = Theme.of(context).scaffoldBackgroundColor;
    final page = SlideTransition(
      position: cover.drive(
        Tween(begin: Offset.zero, end: const Offset(-.08, 0)),
      ),
      child: ScaleTransition(
        scale: cover.drive(Tween(begin: 1, end: .96)),
        child: SlideTransition(
          position: enter.drive(
            Tween(begin: const Offset(.35, 0), end: Offset.zero),
          ),
          child: FadeTransition(
            opacity: animation.drive(
              CurveTween(curve: const Interval(0, .2, curve: Curves.easeOut)),
            ),
            child: AnimatedBuilder(
              animation: enter,
              builder: (context, child) => ClipRRect(
                borderRadius: BorderRadius.circular(32 * (1 - enter.value)),
                clipBehavior: enter.value < 1 ? Clip.antiAlias : Clip.none,
                child: child,
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
    // Only while another page covers this one: fills the edges it moves away
    // from, which would otherwise show black.
    return AnimatedBuilder(
      animation: secondaryAnimation,
      builder: (context, child) => ColoredBox(
        color: secondaryAnimation.isDismissed ? Colors.transparent : backdrop,
        child: child,
      ),
      child: page,
    );
  }
}

/// Fades and slides [child] in whenever [page] changes. When [page] is a
/// number (tab index) the slide follows the direction of the move. Only the
/// new page is built, so tabs in an IndexedStack keep their state.
class PageSwitch extends StatefulWidget {
  final Object page;
  final Widget child;
  const PageSwitch({super.key, required this.page, required this.child});
  @override
  State<PageSwitch> createState() => _PageSwitchState();
}

class _PageSwitchState extends State<PageSwitch>
    with SingleTickerProviderStateMixin {
  // Starts at the end: the first page of the app appears without a delay.
  late final controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
    value: 1,
  );
  late final curve = CurvedAnimation(
    parent: controller,
    curve: Curves.easeOutCubic,
  );
  double from = 1;

  @override
  void didUpdateWidget(PageSwitch old) {
    super.didUpdateWidget(old);
    final a = old.page, b = widget.page;
    if (a == b) return;
    from = a is num && b is num && b < a ? -1 : 1;
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.value = 1;
    } else {
      controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    curve.dispose();
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: SlideTransition(
      position: curve.drive(
        Tween(begin: Offset(.18 * from, 0), end: Offset.zero),
      ),
      child: FadeTransition(
        // Not from 0: an empty first frame looks like a flash.
        opacity: curve.drive(Tween(begin: .25, end: 1)),
        child: widget.child,
      ),
    ),
  );
}
