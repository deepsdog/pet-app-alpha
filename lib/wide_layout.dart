import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Layout on tablets and in the browser (Pak D 2026-12-29: "jadi kaya
/// ngezoom gini ... gak usah gede2"): every page is a column of phone-like
/// width in the middle instead of stretching over the whole screen. Phones
/// held upright are narrower than the column and look the same as before.
///
/// Pushed pages get this from the page transitions, so new screens need no
/// extra code.
const maxPageWidth = 480.0;

/// Low windows (laptop browser) get a narrower column, so that a square
/// photo with its header still fits on the screen.
double pageWidth(Size screen) =>
    (screen.height * .6).clamp(400.0, maxPageWidth);

bool isWide(BuildContext context) {
  final screen = MediaQuery.sizeOf(context);
  return screen.width > pageWidth(screen);
}

/// Menu on the left instead of at the bottom.
bool useSideMenu(Size screen) => screen.width >= 720 && screen.height >= 540;

/// Pass as `settings` of a route whose page is black (Flash viewer), so the
/// space beside it is black as well.
const darkSides = RouteSettings(arguments: _DarkSides());

class _DarkSides {
  const _DarkSides();
}

Color sidesOf(BuildContext context, RouteSettings settings) =>
    settings.arguments is _DarkSides
    ? Colors.black
    : Theme.of(context).scaffoldBackgroundColor;

/// Puts [child] in the middle column. The empty sides scroll it too, with the
/// mouse wheel or a finger.
class WidePage extends StatelessWidget {
  final Widget child;
  final Color? sides;
  const WidePage({super.key, this.sides, required this.child});

  static void _scroll(BuildContext context, PointerScrollEvent event) {
    final box = context.findRenderObject()! as RenderBox;
    GestureBinding.instance.handlePointerEvent(
      event.copyWith(position: box.localToGlobal(box.size.center(Offset.zero))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = pageWidth(MediaQuery.sizeOf(context));
    return ColoredBox(
      color: sides ?? Theme.of(context).scaffoldBackgroundColor,
      child: LayoutBuilder(
        builder: (context, box) {
          final side = math.max(0.0, (box.maxWidth - width) / 2);
          final viewId = View.of(context).viewId;
          Widget margin() => SizedBox(
            width: side,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerSignal: (e) {
                if (e is PointerScrollEvent) _scroll(context, e);
              },
              child: GestureDetector(
                excludeFromSemantics: true,
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: (d) => _scroll(
                  context,
                  PointerScrollEvent(
                    viewId: viewId,
                    scrollDelta: Offset(0, -d.delta.dy),
                  ),
                ),
              ),
            ),
          );
          // Always the same tree, so turning the tablet keeps the page state.
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              margin(),
              Expanded(child: child),
              margin(),
            ],
          );
        },
      ),
    );
  }
}
