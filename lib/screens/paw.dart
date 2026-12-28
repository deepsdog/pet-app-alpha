// Kumpaw's own shape: a paw. Used as the "tos kaki" icon and as the frame
// around Flash avatars (the avatar is the pad, with four toes above it).
import 'dart:math';

import 'package:flutter/material.dart';

import '../theme.dart';

/// Pad centre and radius, as parts of the size of the paw.
const _padY = .62, _padR = .38;

class _PawPainter extends CustomPainter {
  final Color color;

  /// Line width, or null for a filled paw.
  final double? stroke;

  /// Toes stay filled when only the pad is drawn as a line (Flash frame).
  final bool solidToes;
  final bool shadow;
  const _PawPainter({
    required this.color,
    this.stroke,
    this.solidToes = false,
    this.shadow = false,
  });

  void _paw(Canvas canvas, Size size, Paint pad, Paint toe) {
    final s = size.shortestSide;
    final inset = stroke == null ? 0.0 : stroke! / 2;
    if (solidToes) {
      canvas.drawCircle(Offset(s * .5, s * _padY), s * _padR - inset, pad);
    } else {
      // Icon: a flatter pad and larger toes stay readable at 18-26 px.
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(s * .5, s * .70),
          width: s * .60 - 2 * inset,
          height: s * .46 - 2 * inset,
        ),
        pad,
      );
    }
    final (w, h) = solidToes ? (.17, .23) : (.20, .29);
    for (final (x, y, turn) in const [
      (.11, .36, -.45),
      (.345, .15, -.15),
      (.655, .15, .15),
      (.89, .36, .45),
    ]) {
      final side = solidToes ? 0.0 : inset;
      canvas
        ..save()
        ..translate(s * x, s * y)
        ..rotate(turn)
        ..drawOval(
          Rect.fromCenter(
            center: Offset.zero,
            width: max(s * w - 2 * side, 1),
            height: max(s * h - 2 * side, 1),
          ),
          toe,
        )
        ..restore();
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (shadow) {
      final p = Paint()
        ..color = Colors.black38
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9);
      _paw(canvas, size, p, p);
    }
    final fill = Paint()..color = color;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke ?? 0;
    final pad = stroke == null ? fill : line;
    _paw(canvas, size, pad, solidToes ? fill : pad);
  }

  @override
  bool shouldRepaint(_PawPainter old) =>
      old.color != color ||
      old.stroke != stroke ||
      old.solidToes != solidToes ||
      old.shadow != shadow;
}

/// Paw icon: outlined, or filled when I already gave a "tos kaki".
class PawIcon extends StatelessWidget {
  final bool filled, shadow;
  final double? size;
  final Color? color;
  const PawIcon({
    super.key,
    this.filled = false,
    this.shadow = false,
    this.size,
    this.color,
  });
  @override
  Widget build(BuildContext context) {
    final icon = IconTheme.of(context);
    final s = size ?? icon.size ?? 24;
    return CustomPaint(
      size: Size.square(s),
      painter: _PawPainter(
        color: color ?? icon.color ?? KumpawColors.ink,
        stroke: filled ? null : s * .08,
        shadow: shadow,
      ),
    );
  }
}

/// Round [child] as the pad of a paw; brown when [active] (new Flash).
class PawFrame extends StatelessWidget {
  final double size;
  final bool active;

  /// Builds the round content for the given diameter.
  final Widget Function(double diameter) builder;
  const PawFrame({
    super.key,
    required this.size,
    required this.active,
    required this.builder,
  });
  @override
  Widget build(BuildContext context) {
    final line = active ? 3.0 : 1.5;
    final d = size * _padR * 2 - 2 * line - 3;
    return CustomPaint(
      size: Size.square(size),
      painter: _PawPainter(
        color: active ? KumpawColors.coralDeep : const Color(0xffd9c3a5),
        stroke: line,
        solidToes: true,
      ),
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          children: [
            Positioned(
              left: (size - d) / 2,
              top: size * _padY - d / 2,
              child: ClipOval(
                child: SizedBox.square(dimension: d, child: builder(d)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
