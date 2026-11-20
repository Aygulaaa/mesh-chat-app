import 'dart:math';

import 'package:flutter/material.dart';

import '../../../../core/ui/theme/app_theme.dart';

/// Soft gradient with a faint doodle pattern of "mesh" nodes and hearts.
/// Painted once and cached by a RepaintBoundary.
class ChatWallpaper extends StatelessWidget {
  const ChatWallpaper({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(gradient: palette.chatBackground),
      child: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(painter: _DoodlePainter(palette.chatPattern)),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _DoodlePainter extends CustomPainter {
  _DoodlePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = Random(7); // fixed seed → same pattern every frame
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    final fill = Paint()..color = color;
    const cell = 92.0;

    for (var y = -cell / 2; y < size.height + cell; y += cell) {
      for (var x = -cell / 2; x < size.width + cell; x += cell) {
        final o = Offset(
          x + rnd.nextDouble() * 30,
          y + rnd.nextDouble() * 30 + ((x ~/ cell).isOdd ? cell / 2 : 0),
        );
        switch (rnd.nextInt(4)) {
          case 0: // tiny mesh: three linked nodes
            final a = o, b = o + const Offset(22, 8), c = o + const Offset(8, 24);
            canvas
              ..drawLine(a, b, stroke)
              ..drawLine(b, c, stroke)
              ..drawLine(c, a, stroke);
            for (final p in [a, b, c]) {
              canvas.drawCircle(p, 3.2, fill);
            }
          case 1: // heart
            final path = Path()
              ..moveTo(o.dx, o.dy + 5)
              ..cubicTo(o.dx - 10, o.dy - 4, o.dx - 4, o.dy - 12, o.dx, o.dy - 5)
              ..cubicTo(o.dx + 4, o.dy - 12, o.dx + 10, o.dy - 4, o.dx, o.dy + 5);
            canvas.drawPath(path, stroke);
          case 2: // sparkle
            canvas
              ..drawLine(o - const Offset(0, 7), o + const Offset(0, 7), stroke)
              ..drawLine(o - const Offset(7, 0), o + const Offset(7, 0), stroke);
          default: // signal arcs
            for (var r = 6.0; r <= 16; r += 5) {
              canvas.drawArc(
                Rect.fromCircle(center: o, radius: r),
                -pi * 0.75,
                pi / 2,
                false,
                stroke,
              );
            }
            canvas.drawCircle(o, 2.4, fill);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_DoodlePainter old) => old.color != color;
}
